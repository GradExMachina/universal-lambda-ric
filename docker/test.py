"""Build and check handler containers using Docker and an isolated mock."""
import argparse
import os
from contextlib import contextmanager
from pathlib import Path
import subprocess
import time

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = dict(python="app.handler", ruby="app.handler", r="app.R::handler",
              perl="app.handler", julia="app.jl::handler", powershell="app.ps1")
COMPILED = ["cpp", "go", "rust", "swift", "dart", "dotnet", "zig"]
ENV = dict(AWS_LAMBDA_RUNTIME_API="127.0.0.1:9001", AWS_LAMBDA_FUNCTION_NAME="demo",
           AWS_LAMBDA_FUNCTION_VERSION="1", AWS_LAMBDA_FUNCTION_MEMORY_SIZE="1024",
           AWS_LAMBDA_LOG_GROUP_NAME="demo", AWS_LAMBDA_LOG_STREAM_NAME="test",
           AWS_REGION="us-east-1", LAMBDA_TASK_ROOT="/var/task", HOME="/tmp")


def docker(*args):
    return subprocess.check_output(["docker", *args], cwd=ROOT, text=True).strip()


@contextmanager
def container(*args):
    cid = docker("run", "-d", "--read-only", "--tmpfs", "/tmp",
                 "--user", "10001:10001", *args)
    try:
        yield cid
    except Exception:
        print(docker("logs", "--tail", "12", cid)[-2000:])
        raise
    finally:
        docker("rm", "-f", cid)


def check(name, build, snapshot):
    if name == "node":
        subprocess.run(["./docker/node/test.sh"], cwd=ROOT, check=True,
                       env=dict(os.environ, SNAPSTART_HOOKS=str(int(snapshot))))
        return
    image = "universal-ric:" + name
    if build:
        directory = "docker/rust/example" if name == "rust" else "docker/" + name
        ctx = ["--build-context", "app=" + directory] if name in COMPILED else []
        docker("buildx", "build", *ctx, "--provenance=false", "--load", "-f", "docker/Dockerfile",
               "--target", name, "-t", image, ".")
        if name == "go":
            # A warm BuildKit cache must never supply a previous app when
            # the user forgets the named context.
            absent = subprocess.run(
                ["docker", "buildx", "build", "-f", "docker/Dockerfile", "--target", name, "."],
                cwd=ROOT, capture_output=True, text=True,
            )
            if not absent.returncode or "Supply application sources" not in absent.stderr:
                raise RuntimeError("Missing app context was not rejected by the build stage")
    mount = ["-v", f"{ROOT}/docker/tests:/var/task:ro"]
    command = [*mount, image, SCRIPT[name]] if name in SCRIPT else [image]
    run(name, mount, command, snapshot)
    if name == "swift":
        run("swift-stream", mount, [image, "stream"], snapshot)
    if name == "powershell":
        for variant in ["function.ps1::Invoke-Example", "Module::Demo::Invoke-Example"]:
            run(name, mount, [*mount, image, variant], snapshot)


def run(name, mount, command, snapshot):
    env = [v for k, s in ENV.items() for v in ("-e", k + "=" + s)]
    if snapshot:
        env += ["-e", "AWS_LAMBDA_INITIALIZATION_TYPE=snap-start"]
    until = time.monotonic() + 120
    with container("--network", "none", *mount, "--entrypoint", "python",
                   "public.ecr.aws/lambda/python:3.13", "/var/task/mock.py", name, str(int(snapshot))) as server:
        while "ready" not in docker("logs", server):
            if docker("inspect", "-f", "{{.State.Status}}", server) == "exited" or time.monotonic() > until:
                raise TimeoutError("mock failed to start")
            time.sleep(.1)
        with container("--network", "container:" + server, *env, *command) as worker:
            while time.monotonic() < until:
                states = docker("inspect", "-f", "{{.State.Status}}", server, worker).splitlines()
                if "exited" in states:
                    if states[0] != "exited" or docker("wait", server) != "0":
                        raise RuntimeError(name + " failed")
                    print(name, "passed", flush=True)
                    return
                time.sleep(.25)
            raise TimeoutError(name)


if __name__ == "__main__":
    names = [*SCRIPT, *COMPILED, "node"]
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--snapshot", action="store_true", help="Simulate a restore before polling.")
    p.add_argument("--skip-build", action="store_true")
    p.add_argument("hosts", nargs="*", metavar="HOST")
    args = p.parse_args()
    for name in args.hosts or names:
        if name not in names:
            p.error("Expected one of " + ", ".join(names))
        check(name, not args.skip_build, args.snapshot)
