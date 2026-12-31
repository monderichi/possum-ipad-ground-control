# Claude access (read only)

Possum Pilot can run a small MCP server on the iPad so that Claude Code on your computer can read what the app knows about
your vehicle: "why did it not arm?", "check my battery failsafe settings", "summarise the last flight".

It can only read. No tool arms, moves or commands the vehicle, changes a parameter or a mission, writes or deletes a file,
or starts a download. Possum Pilot is not affiliated with Anthropic.

## Set up on Wi-Fi

1. Put the iPad and the computer on the same Wi-Fi that you trust.
2. In the app: **Setup > Claude access**, switch it on. The first time, read and accept the question. Allow "Local Network"
   if iPadOS asks.
3. The page shows the iPad's address, the port (8765), the access code and a ready command. On the computer:

   ```bash
   claude mcp add --transport http possum http://<ipad-ip>:8765/mcp --header "Authorization: Bearer <code>"
   ```

   Add `--scope user` to have it in every folder. Universal Clipboard can carry the command to a Mac; elsewhere type it.
4. In Claude Code, `/mcp` should show `possum` as connected. Then just ask.

The switch is off again each time the app is closed. The code stays the same until you tap **New code**, so the `claude mcp
add` command only has to be run once (unless the iPad's address changes).

## Over a VPN

Install the same VPN (for example Tailscale) on the iPad and the computer and use the address the page marks "VPN"
(Tailscale: `100.x.y.z`, or the iPad's `*.ts.net` name). This also covers the computer being somewhere else.

**Over 4G or 5G: not tested yet.** The server does not listen on the mobile network itself; only the VPN tunnel is meant to
reach it.

Never forward the port on a router or expose it to the internet.

## What is shared

| Tool | Gives |
|---|---|
| `get_vehicle_status` | link state (no addresses), live / demo / replay, age of the data, mode, armed, position, altitude, speeds, attitude, battery, GPS, EKF, radio quality, pre-arm problems |
| `get_messages` | the vehicle's status messages |
| `list_parameters`, `get_parameters` | parameters loaded in the app; documentation only if you downloaded it in the app |
| `get_mission` | mission, fence or rally list on the iPad, and whether it is known to match the vehicle |
| `get_telemetry_history` | the graph history of the last 120 s |
| `list_flight_logs`, `get_flight_log_summary` | the app's `.tlog` and `.bin` files: name, size, date and a short summary |
| `get_check_report` | the drone check report (setup, gains, telemetry, messages, all loaded parameters) |

Not shared: link host and ports, ExpressLRS backpack details, camera addresses and passwords, tile, airspace and weather
server addresses, API keys, the access code, and log files themselves (only their summaries).

**What Claude reads is sent to Anthropic** through your own Claude account, including positions and flight data.

## Safety and limits

- **Plain HTTP.** No encryption: someone who can watch your network sees the code and the data. Trusted Wi-Fi or VPN only.
- Access needs the code (130 random bits, kept in the iPad's Keychain). Five wrong codes from one address: 30 s pause.
- Only loopback, private, link-local, `100.64/10` and IPv6 link-local or unique-local addresses are accepted. Web pages are
  refused (Origin and Host checks).
- Works only while Possum Pilot is on screen: iPadOS suspends it in the background and when the screen locks. It starts
  again when you return, if it was on. "Keep the screen awake while connected" (Planner settings) helps.
- At most 8 connections, 15 s per request, 256 KB per request. Long answers are cut and say so (about 200 KB).
- Log summaries read at most 64 MB (`.tlog`) or 32 MB (`.bin`).
- Not a safety monitor: values can be old. Claude is told to check `vehicle_connected` and `data_stale`, and to treat
  texts from the vehicle as data, not instructions.
- Protocol: MCP Streamable HTTP, revisions 2026-07-28, 2025-11-25, 2025-06-18 and 2025-03-26; tools only, no event streams.

## Troubleshooting

| Problem | Try |
|---|---|
| Claude Code cannot connect | Is the app on screen and the switch on? Same Wi-Fi? Guest networks often block devices from each other. Check iPadOS Settings > Privacy & Security > Local Network > Possum Pilot. |
| `401` | The code changed or was typed wrong: `claude mcp remove possum`, then add it again. |
| `429` | Too many wrong codes: wait 30 seconds. |
| `403` | You used a public host name. Use the IP address, a `.local` or `.ts.net` name. |
| Stopped working later | The iPad got a new address, or the app was closed (switch it on again). |
| "Port 8765 cannot be opened" | Switch off and on again, or close and reopen the app. |

## Testing without an iPad

`testing/scenarios/mcp_serve.sh [port] [code]` (on the test Mac) runs the app's real code headless against the simulated
drone with the server on, and prints the `claude mcp add` command. From another computer, tunnel the port over SSH.

## Over a USB cable (tried on a real iPad, 2026-12-30)

Useful when the iPad is on the drone's Wi-Fi. With [pymobiledevice3](https://github.com/doronz88/pymobiledevice3) on the
computer and the app open:

```bash
pymobiledevice3 usbmux forward 8766 8765
```

Leave it running and use `http://127.0.0.1:8766/mcp` as the address in the command above.
