# Security

Possum Pilot can command real vehicles, so please report a security problem privately and not in a public issue:
open the **Security** tab of this repository and choose **Report a vulnerability**.

Tell us the version (tap the i in the top bar), what an attacker can do, and how to repeat it. This is a volunteer project: we answer as soon as we can, without a promised
time. Please give us time to fix the problem before you publish it. Only the newest version gets fixes.

## Known limits, not bugs

- **MAVLink has no password and no encryption.** Everybody who reaches the port of your vehicle can control it. Use 4G only inside a VPN and never open a port to the internet.
- **Claude access** and unencrypted cameras use plain HTTP or RTSP in your own network. Use them only in a network that you trust.
- Download the app only from the Releases page of this repository. We cannot check copies from other places.
