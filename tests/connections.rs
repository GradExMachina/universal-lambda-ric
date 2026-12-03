// SPDX-License-Identifier: Apache-2.0
use fadews_lambda_ric_core::{Client, Error, Event, Field, Reply};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::thread::{JoinHandle, spawn};
use std::time::Duration;

fn serve(f: impl FnOnce(TcpListener) + Send + 'static) -> (Client, JoinHandle<()>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let client = Client::new(&listener.local_addr().unwrap().to_string(), "tests").unwrap();
    (client, spawn(move || f(listener)))
}

fn accept(listener: &TcpListener, start: &str) -> BufReader<TcpStream> {
    let (s, _) = listener.accept().unwrap();
    s.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
    let mut r = BufReader::new(s);
    let mut head = String::new();
    while !head.ends_with("\r\n\r\n") {
        assert_ne!(r.read_line(&mut head).unwrap(), 0);
    }
    assert!(head.starts_with(start));
    r
}

#[test]
fn abandoning_prefix_disconnects_before_next_poll() {
    const POLL: &str = "GET /2018-06-01/runtime/invocation/next ";
    let (mut client, server) = serve(|listener| {
        let mut first = accept(&listener, POLL);
        first.get_mut().write_all(b"HTTP/1.1 200 OK\r\nLambda-Runtime-Aws-Request-Id: a\r\nContent-Length: 42\r\n\r\n").unwrap();
        assert_eq!(first.read(&mut [0]).unwrap(), 0);
        let mut second = accept(&listener, POLL);
        second.get_mut().write_all(b"HTTP/1.1 200 OK\r\nLambda-Runtime-Aws-Request-Id: b\r\nContent-Length: 1\r\n\r\nx").unwrap();
    });
    let mut event = Event::default();
    assert_eq!(client.poll_prefix(&mut event), Ok(42));
    client.poll(&mut event).unwrap();
    assert_eq!(event.header(Field::RequestId), b"b");
    assert_eq!(event.body(), b"x");
    assert_eq!(client.read_tail(&mut []), Err(Error::InvalidState));
    server.join().unwrap();
}

#[test]
fn dropping_stream_disconnects_without_a_success_terminator() {
    let (mut client, server) = serve(|listener| {
        let mut r = accept(&listener, "POST /2018-06-01/runtime/invocation/a/response ");
        let mut body = Vec::new();
        r.read_to_end(&mut body).unwrap();
        assert_eq!(&body, b"3\r\none\r\n");
    });
    let mut s = client
        .stream(Reply {
            request_id: b"a",
            invocation_id: b"1",
            content_type: b"text/plain",
        })
        .unwrap();
    drop(client);
    s.write(b"one").unwrap();
    drop(s);
    server.join().unwrap();
}
