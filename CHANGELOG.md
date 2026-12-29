# Changelog

## 0.7.4

For Blood 0.0.26. It does the same as 0.7.3, which is the one for Blood 0.0.23.

## 0.7.3

For Blood 0.0.23. It does the same as 0.7.2, which is the one for Blood 0.0.19.

## 0.7.2

- Fixed: a command that ends in a comment, in `&` or in the text of `<<` was never seen to end.
- `encode_keys` knows `Alt`, `Shift` and `Ctrl` with any key, and together: `Alt+Enter`, `Alt+Left`, `Ctrl+Shift+Up`, `Ctrl+F1`.
- Waiting for an empty pattern ends when the terminal is idle, as without a pattern.
- `call` ends at its time also when the server never stops sending, and keeps 64 MB of an answer at most. It notices an answer sooner.

## 0.7.1

For Blood 0.0.23. It does the same as 0.7.0, which is the one for Blood 0.0.19.

## 0.7.0

- `Job` and `JobView`: work that outlives a call, such as commands in their own channel and followed
  logs, what agents are told of it and the terminal that shows it.
- `sh_quote`, `sh_quote_path`, `posix_command` and `follow_command`.

## 0.6.0

- Bodies in chunks, which RFC 9112 says a recipient must read, in requests and in what `call` gets.
  They used to be refused with 411.

## 0.5.0

Read against RFC 9112, RFC 9110 and ECMA-48:

- A missing or repeated `Host` gets 400 (it was 403); one that isn't loopback still gets 403.
- `Expect: 100-continue` is answered, so clients that wait for it don't stall. Hosts that call
  `handle` themselves: see `wants_continue` and `CONTINUE`.
- Chunked bodies get 411 (it was 501), and `Transfer-Encoding` with `Content-Length` 400.
- `Allow` with 405, `WWW-Authenticate` with 401, `Date` with every answer, and no body after `HEAD`.
- Accepts every legal header name, targets in absolute form, later 1.x versions and an empty line
  before the request. Refuses targets with a space, a fragment or bytes outside ASCII.
- `call` skips interim answers and fails when an answer was cut short.
- `strip_ansi` recovers from sequences cut short by CAN, SUB or ESC; before, a title never closed
  hid the rest of the output.
- Keys: `Ctrl` with arrows, function keys, space, `@`, `^`, `_` and `?`. `Ctrl+Up` was sent as `Ctrl+U`.

## 0.4.0

- `POST /api/v1/sessions/ssh` opens a session the user saved. Breaking: hosts must handle
  `Action.OpenSaved`.

## 0.3.0

- `parse_runtime` and `call`: a client for the server, for tools and MCP servers.

## 0.2.0

- Routes: open a local shell, close a terminal, `exec` and `wait`.
- `Exec` and `Wait`: pure state machines the host drives from its loop.
- `Server.is_waiting`, and a pending request is dropped when its client disconnects.
- Breaking: `Action` has four new variants.
- `cmd` exit codes are read with `%^errorlevel%` (ams-term's `%errorlevel%` expands before the
  command runs).

## 0.1.0

First version: health, session list, screen, output and input routes; bearer token and
permission modes; non-blocking loopback server.
