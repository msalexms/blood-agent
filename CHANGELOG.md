# Changelog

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
