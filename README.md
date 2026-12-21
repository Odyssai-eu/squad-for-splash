<img src="assets/AppIcon-1024.png" width="128" alt="Squad for Splash icon">

# Squad for Splash

Several Macs running [Splash](https://github.com/incoai/splash) answer as one OpenAI-compatible server.

Independent project, not affiliated with or endorsed by Inco. Splash is a project of Inco.

## What it does

Squad for Splash is a menu bar app: on each Mac it runs a Splash installed separately, and one Mac, the
master, puts every Mac behind one OpenAI-compatible address:

- each node gets at most as many requests as it runs at once (read from its own `/status`); when every
  node is busy, a request **waits in the master's queue**, it is not refused;
- a conversation stays on the node that served it while that node has room, so it reuses its prompt cache;
- a new conversation goes to the least loaded node;
- a node that stops answering `/ready` is left out until it comes back;
- a node's answer is copied byte for byte: a 4xx from Splash reaches the client unchanged, streams
  included;
- a status page at `/` and the same data as JSON at `/status`.

No keys, no accounts: Squad is meant for a private network.

## Install

Requires what Splash requires: an Apple M3 or newer, on macOS 26.4 or later.

Download the notarized `Squad-for-Splash-<version>.dmg` from the
[latest release](https://github.com/Odyssai-eu/squad-for-splash/releases/latest) and drag **Squad for Splash** to Applications, on each
Mac. Squad uses the Splash it finds on the Mac (`SQUAD_SPLASH`, `splash` on the `PATH`, `~/.local/bin`,
Homebrew); without one, its **Splash** tab installs the latest official release, checked by sha256, under
`~/Library/Application Support/Squad for Splash/`. Splash is never inside the app.

## Use

- **One master.** In the **Cluster** tab keep the role *master*; in the **Splash** tab enter the model and
  the `splash serve` options (the recipe). Clients use `http://<master>:8800/v1` (the menu copies it).
- **Replicas.** On the other Macs choose the role *replica* and the same cluster name. The master finds
  them by Bonjour, pushes its recipe, and routes to their Splash as soon as it is ready.
- **Continuous batching.** In the **Settings** tab of the master choose how many requests each Mac runs at once,
  1 (off) to 4. It writes `--max-concurrent-requests` in the recipe, so it applies to the whole cluster. When a Mac
  lacks the memory for that many, Splash runs fewer: lower `--max-context` or, for a mixture of experts read from
  the SSD, `--expert-memory`. Measure before raising it: on a 16 GB Mac whose memory did not hold the whole model,
  four requests together took as long as one after the other, and 1 is the better level there.
- The first time, macOS asks the master for local network access: allow it. A replica only receives
  connections and is not asked.

## How requests are placed

- **Conversation**: a request carries its conversation in `session_id` (body) or the `X-Session-Id` header.
  Without either, Squad recognizes a conversation by its beginning, up to and including the first user
  message: that part does not change from one turn to the next. Requests that begin exactly alike and
  run at the same time are separate conversations: they are spread over the Macs.
- **The next turn of a conversation goes back to its node while that node has a free slot**, to reuse its cache. When its node is
  full, the request goes to the least loaded node with a free slot and the conversation moves there; it
  waits only when every node is full (a request queued behind one busy node gets no byte, and clients that
  time out and retry would pile up on it).
- **No node ready**: `--when-down error` (default) answers 503 `no_node_available` at once;
  `--when-down wait` keeps the request queued until a node is ready again.
- **A node that fails before answering** (no connection, 502, 503, 504) is marked down and the request is
  tried once on another node. Once the first byte has reached the client, nothing is replayed.

## Limits

- Reach nodes by IP address. Splash refuses a host name it was not told about with 403, and the message
  names the `--allowed-host` option to add on the node.
- Squad runs no model and reads no prompt beyond the conversation key; what a node serves is what its
  `splash serve` options say.

## Related

Squad is the standalone tool for people who run Splash on several Macs. Odyssai-one, a separate project,
bundles its own multi-Mac mode; Squad does not depend on it.

## Develop

```sh
uv run --group dev pytest -q
```

## License

Squad for Splash is under the [Apache License 2.0](LICENSE), like Splash. The app includes Python 3.12, under
the Python Software Foundation License.
