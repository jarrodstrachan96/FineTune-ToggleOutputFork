# FineTune — Toggle Output fork

This fork of [FineTune](https://github.com/ronitsingh10/FineTune) adds:

- **Toggle Output Device shortcut.** Settings → Shortcuts → Toggle Output Device switches the Mac's output to the next device marked with the toggle icon in the menu. A pop-up shows the new device at the bottom of every display. It's slightly see-through so it doesn't hide what's underneath.
- **Input EQ.** Open the slider icon next to a microphone in the menu's Input tab for the same 10-band EQ and presets the app rows have. See [Input EQ and FineTune Mic](#input-eq-and-finetune-mic).
- **Updates from this fork's releases.** Settings → Updates checks this repository's GitHub releases (not the official FineTune's), and the menu shows an Update button when a new release is out. "Update automatically" checks once a day and installs in the background. It's off by default; with it off, FineTune only checks when you click Check Now.

## Input EQ and FineTune Mic

macOS doesn't let one app process another app's microphone, so the input EQ works through a virtual microphone, **FineTune Mic** ([FineTuneMic/](FineTuneMic/), built from [BlackHole](https://github.com/ExistentialAudio/BlackHole), GPL-3.0):

1. The first time you open a microphone's EQ, click **Install FineTune Mic**. macOS asks for your password, sound stops for a moment while macOS audio restarts, and FineTune reopens.
2. Turn the EQ on for your microphone. FineTune makes FineTune Mic the Mac's default input. FineTune keeps showing your real microphone as the selected input, and device priority and "lock input device" still apply to it.
3. Apps that use the default input (or that you point at FineTune Mic) hear the equalized microphone. FineTune only opens the real microphone while an app is recording, so the mic-in-use indicator isn't on all the time.

Turning the EQ off, or quitting FineTune, switches the default input back to the real microphone. Remove the driver from Settings → Audio → Input EQ.

## Building

Needs Xcode in /Applications.

```bash
scripts/build-local-install.sh   # build, embed FineTune Mic, sign, install to /Applications
scripts/build-app.sh             # build only → build/FineTune.app
scripts/build-mic-driver.sh      # just the driver → build/FineTuneMic.driver (Command Line Tools are enough)
```

The version comes from [scripts/version.env](scripts/version.env): the upstream FineTune version plus this fork's revision (1.9.0.2 is this fork's second release based on FineTune 1.9.0).

**Keeping permissions across updates:** macOS ties FineTune's Microphone, Audio Capture and Accessibility permissions to its code signature. Run `scripts/create-signing-identity.sh` once to create a local signing certificate; build-app.sh then signs with it, and updates keep those permissions. Without it, builds are ad-hoc signed and macOS may ask for permissions again after each update. The updater only installs a release signed by the same certificate as the running copy.

## Releasing

```bash
scripts/release.sh 1.9.0.2
```

This bumps [scripts/version.env](scripts/version.env), builds and zips `FineTune-1.9.0.2.zip`, commits, tags `v1.9.0.2`, pushes, and publishes the GitHub release. The updater reads the latest release of the repository named in `FineTune/Info.plist` (`FineTuneReleasesRepository`), which must be public.
