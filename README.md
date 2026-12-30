<p align="center"><img src=".github/header.svg" alt="blood-agent: Let AI tools drive your app's terminals over loopback HTTP" width="100%"></p>

# blood-agent

[![CI](https://github.com/msalexms/blood-agent/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/msalexms/blood-agent/actions/workflows/test.yml) [![Release](https://img.shields.io/github/v/release/msalexms/blood-agent?color=d3202f)](https://github.com/msalexms/blood-agent/releases) ![Blood 0.0.26](https://img.shields.io/badge/Blood-0.0.26-d3202f) ![Platforms: Linux, Windows](https://img.shields.io/badge/platform-Linux%20%7C%20Windows-grey) [![Licence: MIT](https://img.shields.io/badge/licence-MIT-grey)](LICENSE)
[![BloodPkg](https://bloodpkg.org/badge/msalexms/blood-agent.svg)](https://bloodpkg.org/pkg/msalexms/blood-agent/)

**A local agent API for terminal apps written in Blood.**

AI tools list the app's terminals, open and close local shells, read them, type into them, run
commands and wait for output, over HTTP on `127.0.0.1` with a bearer token and permission modes. It
speaks the wire format of [ams-term](https://github.com/msalexms/ams-term)'s agent API, so the same
clients work for those routes.

Requires Blood 0.0.26. With Blood 0.0.23, use [`v0.7.3`](https://github.com/msalexms/blood-agent/tree/v0.7.3); with Blood 0.0.19, [`v0.7.2`](https://github.com/msalexms/blood-agent/tree/v0.7.2). Blood is pre-alpha, so expect this library to change with it.

## Features

- A non-blocking server your own loop polls; your app keeps the terminals.
- Three modes: Full Access, Read Only and Paused.
- `Exec` runs a command and returns its output and exit code; `Wait` waits for a text or for silence.
- `Job` and `JobView`: commands, followed logs and other work that outlives a call, read in pieces,
  and the terminal where the user watches them.
- Browser requests and foreign `Host` headers are refused.
- A client side for command-line tools and MCP servers: `parse_runtime` and `call`.
- The whole API also as a pure function, `handle`.

## Install

In your `package.blood`:

```blood
deps: [
    Dep { name: "agent", source: .Git { url: "https://github.com/msalexms/blood-agent", tag: "v0.7.4" }, caps: [.Clock, .Net] }
]
```

Then run `blood pkg lock`.

## Quick start

The library owns the protocol; your app owns the terminals. Poll the server from your loop, do
what each request asks and reply. `.Exec` and `.Wait` take longer than one turn: keep a state
machine and reply when it yields. In this sketch `app` stands for your program:

```blood
priv struct Running { priv conn: u64, priv session: str, priv exec: agent.Exec, priv done: bool }

// Once per turn of the loop.
for request in server.poll(config, app.mode) {
    let conn = request.conn
    match request.action {
        .Health => server.reply(conn, agent.health_response(config, app.mode, app.count())),
        .ListSessions => server.reply(conn, agent.sessions_response(app.sessions().view_of())),
        .ReadScreen { id, tail } => server.reply(conn, app.screen(id, tail)),
        .ReadOutput { id, since, max_bytes, strip } => server.reply(conn, app.output(id, since, max_bytes, strip)),
        .SendInput { id, input } => server.reply(conn, app.type_into(id, input)),
        .OpenLocal { request: wanted } => server.reply(conn, app.open(wanted)),   // agent.session_response(..)
        .OpenSaved { saved_id, title } => server.reply(conn, app.open_saved(saved_id, title)),
        .CloseSession { id } => server.reply(conn, app.close(id)),                // agent.closed_response(id)
        .Exec { id, command, timeout_ms, max_bytes } => {
            // Unknown `id`: reply agent.session_not_found(id) instead.
            let run = agent.Exec.new(app.shell(id), command, app.random_token(), timeout_ms, max_bytes, app.output_seq(id), now_ms)
            app.write(id, run.input())
            app.execs.push(Running { conn, session: id.clone(), exec: move run, done: false })
        },
        .Wait { id, spec } => {
            let watch = agent.Wait.new(spec, app.output_seq(id), now_ms)
            // `since_seq` may ask for older output: feed `watch` from your buffer,
            // starting at `watch.seq()`, then keep it like an exec.
        },
    }
}
// `fresh` is what the PTY of each session printed this turn, `seq` the offset just past it.
for i in 0..app.execs.len() {
    if !server.is_waiting(app.execs[i].conn) {
        app.execs[i].done = true                       // the client hung up
    } else if app.execs[i].exec.feed(fresh.view_of(), seq, now_ms) is .Some(result) {
        server.reply(app.execs[i].conn, agent.command_response(result))
        app.execs[i].done = true
    }
}
```

## Guide

### Exec and Wait

What each turn owes an `Exec` or `Wait`:

- Feed it every byte its terminal printed since the last turn, in order and only once, with the
  offset just past them; feed empty bytes when there are none, or it never times out.
  `now_ms` is any clock in milliseconds that does not go back.
- When `feed` returns a result, reply and drop it.
- When the terminal closes, reply with `exec.finish(false, now_ms)` or `wait.finish()`.
- When `server.is_waiting(conn)` turns false, drop it. The command keeps running in the shell.

The `token` of an exec must be new each time and made of letters and digits (12 random hex
digits). It goes into `__AMS_S_<token>__` / `__AMS_E_<token>__` markers, so a host that paints
an SSH stream can hide the wrapper line with `termstream.EchoFilter` and the same token.

Answer an unknown terminal with `agent.session_not_found(id)`, and failures with
`agent.open_failed(reason)`, `agent.exec_failed(reason)` or `agent.error_response(500, message)`.

### Jobs

A `Job` is the state of work that runs apart from the terminals; your app runs it and keeps its
output, for example in the `OutputRing` of
[blood-termstream](https://github.com/msalexms/blood-termstream).

```blood
if agent.jobs_refusal(jobs.view_of()) is .Some(why) { return refuse(why) }
let job = agent.Job.new("job-1", session, .Command, "make", now_ms)
show(view_.command(job.id, "make", .None, "10:00:00"))
// As it prints:
show(view_.output(job.id, job.title, fresh.view_of()))
// When it ends:
job.finish(.Some(0), .None, now_ms)
show(view_.end(job, now_ms))
// What the agent gets, now or whenever it asks:
let told = agent.job_output_json(job, piece, !agent.job_has_more(job, piece), now_ms)
```

`JobView` turns the work of several jobs into bytes for one terminal, and says whose each piece is.
Call `touch` when somebody reads a job: a followed log nobody has read for ten minutes
`is_forgotten`. `sh_quote`, `sh_quote_path`, `posix_command` and `follow_command` write lines for a
POSIX shell.

### Without the server helper

`agent.handle(bytes, config, mode)` is the whole API as a pure function: it says to read more, send
a reply, or perform an action. `agent.encode_response` turns the reply into bytes.

### The client side

`parse_runtime` and `call` read `runtime.json` and send one request.

### Routes

| Route | Mode needed |
|---|---|
| `GET /health` | any, no token |
| `GET /api/v1/sessions` | Full Access, Read Only |
| `GET /api/v1/sessions/{id}/screen?tail=N` | Full Access, Read Only |
| `GET /api/v1/sessions/{id}/output?since=N&max_bytes=N&strip=true` | Full Access, Read Only |
| `POST /api/v1/sessions/{id}/wait` with `{"pattern", "idle_ms", "timeout_ms", "since_seq"}` | Full Access, Read Only |
| `POST /api/v1/sessions/{id}/input` with `{"text": "...", "keys": ["Enter"]}` | Full Access |
| `POST /api/v1/sessions/{id}/exec` with `{"command", "timeout_ms", "max_bytes"}` | Full Access |
| `POST /api/v1/sessions/ssh` with `{"saved_id", "title"}` | Full Access |
| `POST /api/v1/sessions/local` with `{"shell", "command", "args", "cwd", "cols", "rows", "title"}` | Full Access |
| `DELETE /api/v1/sessions/{id}` | Full Access |

`keys` are sent before `text`. `POST` bodies need `Content-Type: application/json`.
`timeout_ms` is kept within 200 to 120000 (30000 for exec and 15000 for wait when absent).
`pattern` is a plain substring: `is_regex: true` gets 400. `idle_ms` counts only without a
`pattern`.

### Security

- The server binds `127.0.0.1` only.
- A `Host` header that is not loopback, or any `Origin` header, gets 403 (400 with no `Host`), so web
  pages and DNS rebinding cannot reach the API.
- Tokens are compared in constant time. The app makes the token (from `std.sys.Random`) and
  stores it; `agent.runtime_json` builds the `runtime.json` clients read it from. With
  `token: .None` in `Config`, no token is asked for.
- Heads are limited to 16 KiB, bodies to 4 MiB, connections to 16; slow clients are dropped.
- `GET /health` tells any local process the version, terminal count and mode.

## API

| Name | What it is |
| --- | --- |
| `Server.open`, `port`, `poll`, `reply`, `is_waiting`, `close` | the server |
| `Config`, `Limits`, `Mode` | token, version, limits and what agents may do |
| `Pending`, `Action` | what a request asks your app to do |
| `health_response`, `sessions_response`, `screen_response`, `output_response` and the rest | the replies |
| `Exec.new`, `input`, `feed`, `finish`; `Wait.new`, `seq`, `feed`, `finish` | commands and waits over several turns |
| `Job.new`, `finish`, `touch`, `is_forgotten`; `job_json`, `job_output_json` | work that outlives a call |
| `JobView.new`, `command`, `output`, `end`, `note` | the terminal that shows it |
| `sh_quote`, `sh_quote_path`, `posix_command`, `follow_command` | lines for a POSIX shell |
| `handle`, `encode_response`, `wants_continue` | the API without sockets |
| `parse_runtime`, `call`, `runtime_json` | finding and calling a server |
| `strip_ansi`, `encode_keys` | terminal output as plain text, and named keys as bytes |

## Platforms

Linux and Windows. Every change is tested on Linux.

## Standards

| Document | What is covered |
| --- | --- |
| [RFC 9112](https://www.rfc-editor.org/rfc/rfc9112), [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110) | the HTTP/1.1 a loopback API needs: one request per connection, bodies framed by `Content-Length` or in chunks, `Expect: 100-continue`. Not TLS, persistent connections or other transfer codings |
| [RFC 6750](https://www.rfc-editor.org/rfc/rfc6750) | the token in the `Authorization` header |
| ECMA-48 and [xterm's sequences](https://invisible-island.net/xterm/ctlseqs/ctlseqs.html) | what `strip_ansi` removes and the bytes of named keys |

Arrows are sent in their normal form, not the one of application mode.

## Limits

- One request per connection (`Connection: close`). Trailers after a chunked body are dropped.
- At most 16 connections at once, pending execs and waits included.
- `poll` never blocks and there is nothing to wait on, so call it on each turn of your loop.
  A request you never `reply` to holds its connection until the client leaves.
- Exec reads the output from the raw stream, so it sees what the shell and ConPTY wrote: a line
  wider than the terminal may come back broken at the width, with the character at the break
  repeated (seen with PowerShell and Git bash).
- A timed out command is not interrupted. Two execs in one terminal at the same time interleave.
- No regular expressions, WebSocket or MCP. SSH sessions can only be opened if the user saved them.

## Development

```sh
blood test
```

## Related

- [blood-termstream](https://github.com/msalexms/blood-termstream): `EchoFilter`, to hide the wrapper of an exec.
- [blood-winshells](https://github.com/msalexms/blood-winshells): the shells to offer when one is opened.
- [blood-mcp](https://github.com/msalexms/blood-mcp): to offer these terminals to AI tools as an MCP server.

## Licence

MIT, see [LICENSE](LICENSE).
