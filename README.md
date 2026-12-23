# blood-agent

A local agent API for terminal apps written in [Blood](https://github.com/anomalyco/blood):
AI tools list the app's terminals, read them and type into them over HTTP on `127.0.0.1`,
with a bearer token and permission modes. It speaks the wire format of ams-term's agent API,
so the same clients work for those routes.

```
Dep { name: "agent", source: .Git { url: "https://github.com/OWNER/blood-agent", tag: "v0.1.0" } }
```

## Use

The library owns the protocol; your app owns the terminals. Poll the server from your loop,
do what each request asks and reply:

```
priv fn perform(mut app: App, config: agent.Config, action: agent.Action) -> agent.Response {
    match action {
        .Health => agent.health_response(config, app.mode, app.terminal_count()),
        .ListSessions => agent.sessions_response(app.sessions().view_of()),
        .ReadScreen { id, tail } => app.screen(id, tail),          // agent.screen_response(..)
        .ReadOutput { id, since, max_bytes, strip } => app.output(id, since, max_bytes, strip),
        .SendInput { id, input } => app.type_into(id, input),      // agent.input_response(id)
    }
}

fn run(mut app: App) needs { std.sys.Net, std.sys.Clock } fails { std.sys.IoError } {
    let server = agent.Server.open(7878)?
    let config = agent.Config { token: .Some(app.token.clone()), version: "1.0.0", port: server.port(), limits: agent.Limits {} }
    while app.running {
        for request in server.poll(config, app.mode) {
            server.reply(request.conn, perform(mut app, config, request.action))
        }
        app.frame()
    }
    server.close()
}
```

Answer an unknown terminal with `agent.session_not_found(id)` and a failure with
`agent.error_response(500, message)`.

Without the server helper, `agent.handle(bytes, config, mode)` is the whole API as a pure
function: it says to read more, send a reply, or perform an action. `agent.encode_response`
turns the reply into bytes.

## Routes

| Route | Mode needed |
|---|---|
| `GET /health` | any, no token |
| `GET /api/v1/sessions` | Full Access, Read Only |
| `GET /api/v1/sessions/{id}/screen?tail=N` | Full Access, Read Only |
| `GET /api/v1/sessions/{id}/output?since=N&max_bytes=N&strip=true` | Full Access, Read Only |
| `POST /api/v1/sessions/{id}/input` with `{"text": "...", "keys": ["Enter"]}` | Full Access |

`keys` are sent before `text`. `POST` bodies need `Content-Type: application/json`.

## Security

- The server binds `127.0.0.1` only.
- A `Host` header that is missing or not loopback, or any `Origin` header, gets 403, so web
  pages and DNS rebinding cannot reach the API.
- Tokens are compared in constant time. The app makes the token (from `std.sys.Random`) and
  stores it; `agent.runtime_json` builds the `runtime.json` clients read it from.
- Heads are limited to 16 KiB, bodies to 4 MiB, connections to 16; slow clients are dropped.
- `GET /health` tells any local process the version, terminal count and mode.

## Limits

One request per connection (`Connection: close`), no chunked bodies, no `Expect: 100-continue`.
`poll` never blocks and there is nothing to wait on, so call it on each turn of your loop.
A request you never `reply` to holds its connection.

`blood test` runs the tests. MIT license.
