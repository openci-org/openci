# genuineci-server

Run these commands from `apps/genuineci-server` with Docker running.
The build uses the Rust toolchain inside Docker.

```sh
docker build -t genuineci-server .
docker run --init --rm -p 127.0.0.1:8080:8080 genuineci-server
```

In another terminal, check for `HTTP/1.1 200 OK` with an empty body.

```sh
curl -i http://127.0.0.1:8080/health
```

To change the listening port, set `PORT` and publish the matching container port.

```sh
docker run --init --rm -d --name genuineci-test -e PORT=9090 -p 127.0.0.1:9090:9090 genuineci-server
curl --retry 5 --retry-connrefused -i http://127.0.0.1:9090/health
docker stop genuineci-test
```
