// SPDX-License-Identifier: Apache-2.0
use crate::napi::*;
use alloc::{boxed::Box, vec::Vec};
use core::ptr::null_mut;
use fadews_lambda_ric_core::{Client, Error, Event, Field, Phase, Reply};

// One pool per Node environment. Only the owning JS thread touches it.
// Each async work item borrows nothing from the pool and owns its socket.
struct Pool {
    template: Client,
    #[allow(clippy::vec_box)] // reuse the stable addresses passed to Node
    idle: Vec<Box<Session>>,
}

#[derive(Clone, Copy, PartialEq)]
enum Delivery {
    Text,
    Binary,
    #[cfg(feature = "json")]
    Json,
}

struct Session {
    client: Client,
    event: Event,
    mode: Delivery,
    outcome: core::result::Result<(), Error>,
    work: Handle,
    deferred: Handle,
}

unsafe extern "C" fn finalize(_: Env, data: Handle, _: Handle) {
    drop(unsafe { Box::from_raw(data.cast::<Pool>()) });
}

fn pool(env: Env) -> Result<*mut Pool> {
    let mut data = null_mut();
    check(unsafe { napi_get_instance_data(env, &mut data) })?;
    if data.is_null() {
        return Err(());
    }
    Ok(data.cast())
}

fn take(env: Env) -> Result<Box<Session>> {
    // No Node calls while this exclusive borrow is live.
    let pool = unsafe { &mut *pool(env)? };
    Ok(pool.idle.pop().unwrap_or_else(|| {
        Box::new(Session {
            client: pool.template.connection(),
            event: Event::default(),
            mode: Delivery::Text,
            outcome: Ok(()),
            work: null_mut(),
            deferred: null_mut(),
        })
    }))
}

fn put(env: Env, mut session: Box<Session>) {
    if let Ok(p) = pool(env) {
        let pool = unsafe { &mut *p };
        if pool.idle.len() < 4 {
            session.work = null_mut();
            session.deferred = null_mut();
            session.event.recycle(8 * 1024 * 1024);
            pool.idle.push(session);
        }
    }
}

impl Session {
    fn invocation(&self, env: Env) -> Result<Handle> {
        let headers = env.object()?;
        for field in Field::ALL {
            if self.mode == Delivery::Text && field == Field::ContentType {
                continue;
            }
            let bytes = self.event.header(field);
            if bytes.is_empty() && field as usize >= Field::Context as usize {
                continue;
            }
            let v = if field == Field::Deadline {
                env.number(self.event.deadline_ms())?
            } else {
                env.string(bytes)?
            };
            env.set(headers, field.key(), v)?;
        }
        let obj = env.object()?;
        #[cfg(feature = "json")]
        if self.mode == Delivery::Json {
            let ct = self.event.header(Field::ContentType);
            if ct.is_empty() || ct.eq_ignore_ascii_case(b"application/json") {
                if let Ok(value) = crate::json::parse_body(env, self.event.body()) {
                    env.set(obj, c"payload", value)?;
                    env.set(obj, c"headers", headers)?;
                    return Ok(obj);
                }
            }
            // Keep the original bytes and attempt ID on invalid/non-JSON input.
        }
        if self.mode != Delivery::Text {
            env.set(obj, c"body", env.binary(self.event.body())?)?;
        } else {
            env.set(obj, c"bodyJson", env.string(self.event.body())?)?;
        }
        env.set(obj, c"headers", headers)?;
        Ok(obj)
    }
}

fn post(env: Env, info: Handle, error: bool) -> Result<Handle> {
    let required = if error { 3 } else { 2 };
    let args = env.args(info, required)?;
    let mut s = take(env)?;
    // Reuse the poll allocation to encode strings once. sendmsg borrows
    // the body, while the core formats the HTTP headers separately.
    let bytes = s.event.scratch();
    let mut append = |v| {
        let first = bytes.len();
        if env.append(bytes, v).is_err() {
            return env.invalid(c"Wrong arguments");
        }
        Ok(first..bytes.len())
    };
    let id = append(args[0])?;
    let cause = if error { append(args[2])? } else { 0..0 };
    let attempt = if env.absent(args[required])? {
        0..0
    } else {
        append(args[required])?
    };
    let body = append(args[1])?;
    let reply = Reply {
        request_id: &bytes[id],
        invocation_id: &bytes[attempt],
        content_type: b"application/json",
    };
    let result = if error {
        s.client
            .invocation_error(reply, &bytes[body], &[], &bytes[cause])
    } else {
        s.client.respond(reply, &bytes[body])
    };
    put(env, s);
    match result {
        Err(Error::InvalidInput) => env.invalid(c"Wrong arguments"),
        // Preserve the published Node RIC contract even on failed POSTs.
        Err(_) => {
            let msg = b"Failed to post invocation result to the Lambda Runtime API\n";
            unsafe { libc::write(2, msg.as_ptr().cast(), msg.len()) };
            env.null()
        }
        Ok(()) => env.null(),
    }
}

unsafe extern "C" fn done(env: Env, info: Handle) -> Handle {
    env.finish(post(env, info, false))
}
unsafe extern "C" fn error(env: Env, info: Handle) -> Handle {
    env.finish(post(env, info, true))
}

unsafe extern "C" fn execute(_: Env, data: Handle) {
    // Node runs complete after execute. The JS thread cannot touch the
    // session while queued. No Node handles are used on this thread.
    let s = unsafe { &mut *data.cast::<Session>() };
    s.outcome = s.client.poll(&mut s.event);
}

unsafe extern "C" fn complete(env: Env, status: i32, data: Handle) {
    let s = unsafe { Box::from_raw(data.cast::<Session>()) };
    unsafe { napi_delete_async_work(env, s.work) };
    let deferred = s.deferred;
    let result = match s.outcome {
        Err(Error::Http(code)) => Err(i32::from(code)),
        Ok(()) if status == 0 => s.invocation(env).map_err(|()| -1),
        _ => Err(-1),
    };
    put(env, s);
    match result {
        Ok(v) => {
            unsafe { napi_resolve_deferred(env, deferred, v) };
        }
        Err(code) => {
            let _ = env.reject(deferred, code);
        }
    }
}

fn queue(env: Env, mode: Delivery) -> Result<Handle> {
    let mut s = take(env)?;
    s.mode = mode;
    let name = env.string(b"Lambda.next")?;
    let mut promise = null_mut();
    check(unsafe { napi_create_promise(env, &mut s.deferred, &mut promise) })?;
    // Transfer the box to complete only if the work was successfully queued.
    // On either setup failure we still own it and must settle the promise.
    let data = Box::into_raw(s);
    unsafe {
        let mut work = null_mut();
        if napi_create_async_work(
            env,
            null_mut(),
            name,
            execute,
            complete,
            data.cast(),
            &mut work,
        ) == 0
        {
            (*data).work = work;
            if napi_queue_async_work(env, work) == 0 {
                return Ok(promise);
            }
            napi_delete_async_work(env, work);
        }
        let s = Box::from_raw(data);
        env.reject(s.deferred, -1)?;
    }
    Ok(promise)
}

unsafe extern "C" fn next(env: Env, _: Handle) -> Handle {
    env.finish(queue(env, Delivery::Text))
}

fn register(env: Env, exports: Handle) -> Result<Handle> {
    let endpoint = env
        .endpoint()
        .ok()
        .and_then(|s| Client::new(core::str::from_utf8(&s).ok()?, "fadews-node/0.1").ok());
    let Some(endpoint) = endpoint else {
        return env.invalid(c"Expected AWS_LAMBDA_RUNTIME_API=host:port");
    };
    let data = Box::into_raw(Box::new(Pool {
        template: endpoint,
        idle: Vec::new(),
    }));
    if unsafe { napi_set_instance_data(env, data.cast(), finalize, null_mut()) } != 0 {
        drop(unsafe { Box::from_raw(data) });
        return Err(());
    }
    env.register(exports, c"next", next)?;
    #[cfg(feature = "json")]
    {
        crate::json::register(env, exports)?;
        env.register(exports, c"receiveJson", receive_json)?;
    }
    env.register(exports, c"done", done)?;
    env.register(exports, c"error", error)?;
    env.register(exports, c"receive", receive)?;
    env.register(exports, c"respond", respond)?;
    env.register(exports, c"reportError", report_error)?;
    env.register(exports, c"initError", init_error)?;
    env.register(exports, c"restoreError", restore_error)?;
    env.register(exports, c"restoreNext", restore_next)?;
    env.register(exports, c"openStream", open_stream)?;
    env.register(exports, c"writeStream", write_stream)?;
    env.register(exports, c"finishStream", finish_stream)?;
    env.register(exports, c"abortStream", abort_stream)?;
    Ok(exports)
}

#[unsafe(no_mangle)]
unsafe extern "C" fn napi_register_module_v1(env: Env, exports: Handle) -> Handle {
    env.finish(register(env, exports))
}
// Extended calls report errors instead of inheriting the legacy POST policy.
unsafe extern "C" fn receive(env: Env, _: Handle) -> Handle {
    env.finish(queue(env, Delivery::Binary))
}

unsafe extern "C" fn respond(env: Env, info: Handle) -> Handle {
    env.finish((|| {
        let a = env.args(info, 4)?;
        let reply = Reply {
            request_id: &env.bytes(a[0])?,
            content_type: &env.bytes(a[2])?,
            invocation_id: &env.bytes(a[3])?,
        };
        let mut s = take(env)?;
        let result = env.with_binary(a[1], |data| s.client.respond(reply, data))?;
        put(env, s);
        env.checked(result)?;
        env.null()
    })())
}
unsafe extern "C" fn report_error(env: Env, info: Handle) -> Handle {
    env.finish((|| {
        let a = env.args(info, 5)?;
        let reply = Reply {
            request_id: &env.bytes(a[0])?,
            content_type: b"application/json",
            invocation_id: &env.bytes(a[3])?,
        };
        let mut s = take(env)?;
        let result = s.client.invocation_error(
            reply,
            &env.bytes(a[1])?,
            &env.bytes(a[4])?,
            &env.bytes(a[2])?,
        );
        put(env, s);
        env.checked(result)?;
        env.null()
    })())
}

fn lifecycle(env: Env, info: Handle, phase: Option<Phase>) -> Result<Handle> {
    let mut s = take(env)?;
    let result = if let Some(phase) = phase {
        let a = env.args(info, 2)?;
        s.client
            .lifecycle_error(phase, &env.bytes(a[0])?, &env.bytes(a[1])?)
    } else {
        s.client.restore_next()
    };
    put(env, s);
    env.checked(result)?;
    env.null()
}
unsafe extern "C" fn init_error(env: Env, info: Handle) -> Handle {
    env.finish(lifecycle(env, info, Some(Phase::Init)))
}
unsafe extern "C" fn restore_error(env: Env, info: Handle) -> Handle {
    env.finish(lifecycle(env, info, Some(Phase::Restore)))
}
unsafe extern "C" fn restore_next(env: Env, info: Handle) -> Handle {
    env.finish(lifecycle(env, info, None))
}

unsafe extern "C" fn open_stream(env: Env, info: Handle) -> Handle {
    env.finish((|| {
        let a = env.args(info, 3)?;
        let reply = Reply {
            request_id: &env.bytes(a[0])?,
            content_type: &env.bytes(a[1])?,
            invocation_id: &env.bytes(a[2])?,
        };
        let mut s = take(env)?;
        let result = s.client.stream(reply);
        put(env, s);
        env.wrap(env.checked(result)?)
    })())
}

unsafe extern "C" fn write_stream(env: Env, info: Handle) -> Handle {
    env.finish((|| {
        let a = env.args(info, 2)?;
        let slot = env.slot(a[0])?;
        // A live type-tagged argument roots the slot. There are no JS or
        // Node-API calls inside the exclusive borrow.
        let result = env.with_binary(a[1], |data| unsafe {
            (*slot).as_mut().ok_or(Error::InvalidState)?.write(data)
        })?;
        env.checked(result)?;
        env.null()
    })())
}

unsafe extern "C" fn finish_stream(env: Env, info: Handle) -> Handle {
    env.finish((|| {
        let a = env.args(info, 3)?;
        let kind = env.bytes(a[1])?;
        let body = env.bytes(a[2])?;
        let err = if kind.is_empty() && body.is_empty() {
            None
        } else {
            Some((kind.as_slice(), body.as_slice()))
        };
        let slot = env.slot(a[0])?;
        let stream = env.checked(unsafe { (*slot).take() }.ok_or(Error::InvalidState))?;
        env.checked(stream.finish(err))?;
        env.null()
    })())
}
unsafe extern "C" fn abort_stream(env: Env, info: Handle) -> Handle {
    env.finish((|| {
        let a = env.args(info, 1)?;
        let slot = env.slot(a[0])?;
        drop(env.checked(unsafe { (*slot).take() }.ok_or(Error::InvalidState))?);
        env.null()
    })())
}

#[cfg(feature = "json")]
unsafe extern "C" fn receive_json(env: Env, _: Handle) -> Handle {
    env.finish(queue(env, Delivery::Json))
}
