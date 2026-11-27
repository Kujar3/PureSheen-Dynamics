# The connector: what PureSheenBridge is, and which programs can use it

(This file ships next to `PureSheenBridge` as "About the connector (any MCP client).txt"; in the repository it is
`docs/claude-connector.md`. A few paragraphs name source files and test commands - those are for someone reading the
source, and can be skipped.)

The plugin menu and the installers say "Claude", and the settings folder is called `Claude bridge`. That is naming, not a
limit: the connector is a plain [MCP](https://modelcontextprotocol.io) server, and any program that can start an MCP
server over stdin/stdout can drive the suite — Claude Desktop and Claude Code, Cursor, Windsurf, Codex CLI, Gemini CLI,
and anything built on an MCP SDK. Nothing in the code asks who is on the other end.

Only the suite has a connector end. The nineteen single-module plugins have none.

## How the two halves fit together

    your AI program  --MCP (stdio, JSON-RPC 2.0, one message per line)-->  PureSheenBridge
    PureSheenBridge --TCP, 127.0.0.1 only, one JSON object per line---->  the running suite

`PureSheenBridge` is a small program the AI starts. It installs nothing, keeps no state of its own, opens no port of its
own and reaches nothing but `127.0.0.1`. It reads the registration files of the running suite instances, picks one and
passes each tool call on.

On the plugin side (`src/plugin/Bridge.cpp`, protocol in `src/plugin/BridgeProtocol.h`, commands in
`src/plugin/BridgeCommands.cpp`): while the switch below is on, a listener thread takes connections on a free port on
`127.0.0.1`, and a registration file in the settings folder tells the connector the port and this instance's random
token. A connection that does not open with the right token and protocol version is closed. Every command then runs on
the message thread, like a click in the editor — nothing here touches the audio thread.

## The switch, and where the files are

Options (the sliders button) > **Claude** > **Allow Claude to connect**. Off by default; an instance notices a change
within a second. The flag is one file, shared by every instance:

    <Windows %APPDATA>\PureSheen Dynamics\Claude bridge\allowed
    <Linux   ~/.local/share/PureSheen Dynamics/Claude bridge/allowed
    <macOS   ~/Library/Application Support/PureSheen Dynamics/Claude bridge/allowed

The same folder holds one `<id>.json` per running instance: `{ id, port, token, pid, product, version }`.
`PURESHEEN_BRIDGE_DIR` moves the folder (used by the tests); the plugin and the connector have to see the same value.
The two menu entries under Options > Claude put the helper's path on the clipboard: the Desktop one copies a
`{"mcpServers": {...}}` block, the Code one copies `claude mcp add --scope user puresheen-dynamics -- "<path>"`.

The connector itself is looked for in the place each installer's text names — Windows: the installer's folder; macOS:
`/Applications/PureSheen Dynamics/`; Linux: `/usr/local/bin/PureSheenBridge`, else
`~/.local/share/PureSheen Dynamics/PureSheenBridge` — and, on every system, next to the settings folder.

Guards worth knowing: at most 4 connections at a time, a connection that has not said hello within 3 s is dropped, a
command the message thread has not reached in 15 s is reported as such (a busy host), a request over 2 MB closes the
connection, and JSON deeper than 32 levels is refused before parsing (a stack overflow would take the host down).

## What the connector answers, in MCP terms

    methods:   initialize, ping, tools/list, tools/call      (anything else: -32601)
               notifications are accepted and go unanswered
    initialize answers: protocolVersion echoed back when known, else 2025-06-18.
               known: 2024-11-05, 2025-03-26, 2025-06-18, 2025-11-25
               capabilities: { tools } only - no resources, no prompts, no sampling
               serverInfo: name "puresheen-dynamics", title "PureSheen Dynamics", version = plugin version
               instructions: the short text below
    tools/list answers: name, description, inputSchema, and annotations
               (readOnlyHint, destructiveHint: always false, idempotentHint, openWorldHint: false)
    tools/call answers: { content: [ { type: "text", text: ... } ] }, with "isError": true on a tool error.
               the text is JSON written for a model to read, not for a screen: one line, four decimals
               (more than that is float noise that only costs the reader).

`initialize` also carries the instruction text the model is supposed to work by: it cannot hear the audio and cannot
start playback, so it should ask you to press play, decide from measurements, make small changes, say what it changed
and check the meters afterwards; Bypass and Gain Match stay with you. Well-behaved clients pass that text to the model;
some drop it, and then it is worth pasting into the client's own instructions field.

## The 35 tools

    which instance    list_instances, select_instance
    look at it        get_status, get_meters, get_parameters, list_modules, get_history, get_comparison
    change it         set_parameters, add_module, remove_module, set_chain, reset_module,
                      reset_loudness, reset_comparison, undo, redo
    keep a state      store_snapshot, recall_snapshot, list_presets, load_preset, save_preset
    measure           learn
    the assistant     get_assistant, assistant_listen, assistant_analyse_file, assistant_apply,
                      assistant_set_macro, assistant_settings, assistant_use_reference
    references        get_references, add_reference, remove_reference, select_reference, set_reference_loop

`PureSheenBridge --tools` prints the names. Every tool except the two instance ones takes an optional `instance`.
Everything the connector does is one undo step in the plugin's History, labelled `Claude: ` — including results that
arrive later from the Assistant or Learn.

## Attaching something other than Claude

The path is the helper's path; the key name is up to you.

    # Cursor, Windsurf, and most clients that read a JSON config
    { "mcpServers": { "puresheen-dynamics": { "command": "/usr/local/bin/PureSheenBridge" } } }

    # Codex CLI, ~/.codex/config.toml
    [mcp_servers.puresheen-dynamics]
    command = "/usr/local/bin/PureSheenBridge"

    # Gemini CLI, mcp_config.json
    { "mcpServers": { "puresheen-dynamics": { "command": "/usr/local/bin/PureSheenBridge", "args": [] } } }

A client that only speaks MCP over HTTP or SSE needs a proxy in front; the connector has one transport, stdio. A client
that wants `resources` or `prompts` sees an empty list — the connector offers tools only. A client that expects the
server to call a model (`sampling`) will not get one: the model always sits on the client's side.

Trying it without any model: the repository's own test is a 470-line Python MCP client. It starts `PureSheenDev
bridgehost` (one suite instance playing a test tone, in a temporary bridge folder), starts the connector, speaks MCP
itself — 696 checks, no AI involved:

    cd build-linux && python3 ../tools/bridge/test_bridge.py \
      ./PureSheenBridge_artefacts/Release/PureSheenBridge \
      ./PureSheenDev_artefacts/Release/PureSheenDev

## What "any program can connect" does not mean

The token is the only gate, and it is a file inside your own settings folder: anyone who can read that folder and reach
the port can drive the plugin. That is why the listener is bound to `127.0.0.1` only, and why the switch is off until
you turn it on. There is one shared switch, not one per client: turning it on lets *every* program on that PC that holds
a token connect, and up to four of them at once. `PURESHEEN_BRIDGE_DIR` is the way to run a separate, isolated pair (the
tests use it), not a per-client permission.

The folder name `Claude bridge` and the menu name stay as they are: renaming them would break the setting and the
connector copies of everyone who already uses it.
