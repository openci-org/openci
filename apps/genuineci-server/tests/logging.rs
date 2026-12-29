use std::{
    io::{BufRead, BufReader, Write},
    net::TcpStream,
    process::{Child, Command, Stdio},
    sync::mpsc,
    thread,
    time::Duration,
};

use serde_json::Value;

struct Server(Child);

impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

#[test]
fn logs_startup_and_requests_without_sensitive_data() {
    let mut server = Server(
        Command::new(env!("CARGO_BIN_EXE_genuineci-server"))
            .env("PORT", "0")
            .stdout(Stdio::piped())
            .spawn()
            .unwrap(),
    );
    let stdout = server.0.stdout.take().unwrap();
    let (sender, logs) = mpsc::channel();
    thread::spawn(move || {
        for line in BufReader::new(stdout).lines() {
            if sender.send(line.unwrap()).is_err() {
                break;
            }
        }
    });
    let timeout = Duration::from_secs(5);
    let next_event = || {
        let line = logs.recv_timeout(timeout).expect("missing JSON log");
        assert!(!line.contains("private-"));
        serde_json::from_str::<Value>(&line).unwrap()
    };

    let startup = next_event();
    assert_eq!(startup["address"], "0.0.0.0");
    let port = startup["port"].as_u64().unwrap();

    for (path, route, status) in [
        ("/health", "/health", 200),
        ("/private-path", "unmatched", 404),
    ] {
        let mut stream = TcpStream::connect(format!("127.0.0.1:{port}")).unwrap();
        stream.set_read_timeout(Some(timeout)).unwrap();
        write!(
            stream,
            "GET {path}?token=private-query HTTP/1.1\r\nHost: localhost\r\n\
             Authorization: Bearer private-token\r\nCookie: key=private-cookie\r\n\
             Content-Length: 12\r\nConnection: close\r\n\r\nprivate-body"
        )
        .unwrap();
        let response = BufReader::new(stream).lines().next().unwrap().unwrap();
        assert!(response.starts_with(&format!("HTTP/1.1 {status} ")));

        let event = next_event();
        assert_eq!(event["span"]["method"], "GET");
        assert_eq!(event["span"]["route"], route);
        assert_eq!(event["status"], status);
        assert!(event["latency_ms"].is_number());
    }
}
