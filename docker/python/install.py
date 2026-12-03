"""Install only at image-build time. Keep AWS's serializer and hook registry."""
import importlib.machinery
import importlib.util
import os
from pathlib import Path
import shutil
import sys

from importlib.metadata import version

if not version("awslambdaric").startswith("4."):
    raise SystemExit("Expected Python RIC 4.x")
sys.path[:] = [p for p in sys.path if Path(p).resolve() != Path(__file__).parent.resolve()]
spec = importlib.util.find_spec("runtime_client")
if spec is None or not isinstance(spec.loader, importlib.machinery.ExtensionFileLoader):
    raise SystemExit("Could not locate the native Python RIC")

root = Path(__file__).parent
dest = Path(spec.origin)
shutil.copyfile(root / "runtime_client.abi3.so", dest)
shutil.copytree(root / "licenses", dest.parent / "universal-ric-licenses", dirs_exist_ok=True)
os.environ["AWS_LAMBDA_RUNTIME_API"] = "127.0.0.1:1"
import runtime_client

runtime_client.initialize_client("build-check")
if not callable(runtime_client.restore_next):
    raise SystemExit("The replacement extension did not load")
