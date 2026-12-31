# Install Possum Pilot on your iPad

Possum Pilot is free. It is not in the App Store, so you put it on the iPad yourself with a free program and your own free Apple Account (Apple ID). You pay nothing, to us or to Apple.

**In short:** download the app file, drag it into Sideloadly, click Start, allow it on the iPad. Repeat every 7 days.

## What you need

- An iPad with iPadOS 16 or later, and its USB cable
- A computer with Windows 7 or later, or a Mac with macOS 10.12 or later
- A free Apple Account. You type its password into Sideloadly, a program of another company that we cannot check. If you do not like that, make a second Apple Account just for this.

## Way 1: Sideloadly (recommended)

This is the way we use ourselves, on Windows.

### Prepare the computer (only once)

1. **Windows:** install iTunes and iCloud **from Apple's website**, not from the Microsoft Store. If you have the Microsoft Store versions, remove them first. The links are on the Sideloadly page. A Mac does not need this step.
2. Download Sideloadly from **[sideloadly.io](https://sideloadly.io)** and install it.

### Install the app

3. Download `PossumPilot-iPad-Sideloadly.ipa` from the [Releases page](https://github.com/monderichi/possum-ipad-ground-control/releases). Take it only from there.
4. Connect the iPad with the cable. Unlock it and tap **Trust**.
5. Open Sideloadly. Your iPad appears at the top.
6. Drag the `.ipa` file into the window, enter your Apple Account and click **Start**.
7. Enter the password, and the code that Apple sends you. Wait until Sideloadly says that it is done.

### Allow it on the iPad (only the first time)

8. Open **Settings › General › VPN & Device Management**, tap your Apple Account and then **Trust**.
9. Open **Settings › Privacy & Security › Developer Mode** and switch it on. The iPad restarts and asks once more. You see this switch only after step 7.
10. Open Possum Pilot. When you connect for the first time, the iPad asks for **Local Network**: tap **Allow**, otherwise no Wi-Fi connection works.

No drone at hand? Tap **Try the demo** on the Connect screen.

### Every 7 days: renew it

Apple lets apps from a free account run for 7 days. After that the app does not open until you renew it.

- **By hand:** do steps 4 to 7 again, with the **same** Apple Account and **without deleting the app**. Your logs, parameters and missions stay.
- **By itself:** Sideloadly can renew apps in the background while your computer is on. It also works over Wi-Fi once you have installed by cable and both are in the same network.

**Renew it the day before you fly, not at the field.**

## Way 2: SideStore (renews on the iPad itself)

SideStore needs a computer only for the first installation. We have not tried this way yet.

1. Follow the [SideStore guide](https://docs.sidestore.io/docs/installation/prerequisites). The iPad needs a passcode and Wi-Fi, and SideStore uses a small VPN app on the iPad.
2. Add this source in SideStore, or open the `.ipa` file from the Releases page with it:
   `https://github.com/monderichi/possum-ipad-ground-control/releases/latest/download/apps.json`
3. Install Possum Pilot. Renew it in SideStore before the 7 days are over.

[AltStore Classic](https://faq.altstore.io) works in a similar way and uses the same source, but needs its program running on a computer in your network.

## Way 3: Xcode (for people who change the code)

On a Mac: `brew install xcodegen`, then `xcodegen generate` in the project folder, open `PossumPilot.xcodeproj`, choose your own team under *Signing* and run it on your iPad.
`scripts/package_ipa.sh` builds the `.ipa` file.

## If something goes wrong

| What you see | What to do |
|---|---|
| Sideloadly does not see the iPad | Unlock the iPad, tap *Trust*, try another cable or port. On Windows check that iTunes comes from Apple's website |
| "Untrusted Developer" | Step 8 |
| The iPad asks for Developer Mode | Step 9 |
| The app does not open any more | The 7 days are over: renew it. Do not delete it, that deletes your logs too |
| A message about the maximum number of apps | A free account allows 3 such apps on an iPad, and SideStore itself is one of them. Remove one |
| A message about App IDs | A free account can use 10 app IDs. Wait some days, or use the same account as last time |
| The app is there twice, or your logs are gone | It was installed with another Apple Account. Go back to the first one |
| The app opens but finds no vehicle | *Settings › Privacy & Security › Local Network* must be on for Possum Pilot. Then see [Connect to a vehicle](README.md#connect-to-a-vehicle) |

Still stuck? [Open an issue](https://github.com/monderichi/possum-ipad-ground-control/issues). Never post your Apple Account, password or home address there: everybody can read it.

## Before you fly

You fly at your own risk. Take the propellers off for the first tests, and keep your radio transmitter as the main control. The app has been tested on a real drone, but not every function and not every vehicle.
