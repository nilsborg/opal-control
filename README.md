<img src="Icon/icon.png" width="96" alt="Opal Control icon">

# Opal Control

A macOS menu bar app for two things on my desk: an Opal C1 webcam and an Elgato Key Light Mini.

The C1 forgets its white balance and exposure whenever an app starts or stops using it. Elgato's Control Center does far more than I need. So this app keeps the camera's settings where I put them, and turns the light on when a call starts.

<img src="docs/panel.png" width="380" alt="The Opal Control panel with light sliders, three presets and camera settings">

## What it does

**Light.** Turn it on or off and set brightness and warmth. There are three presets.

| Preset | Brightness | Warmth |
|---|---|---|
| Chill | 50% | 3000 K |
| Normal | 70% | 3250 K |
| Meeting | 100% | 4200 K |

**Calls.** When another app starts using the Opal, the light switches to Meeting. When that app lets go of the camera, the light returns to its earlier state. If you switch the light off during a call, it stays off.

**Desk monitor.** Plugging in a display whose name starts with "LG" switches the light on at its last brightness and colour. Unplugging it switches the light off.

**Camera.** Set white balance, exposure, brightness, contrast, saturation and focus, with an optional live preview. The app writes your settings back each time the camera resets them.

## Requirements

- macOS 14 or later
- Xcode or its Command Line Tools, to build it
- An Opal C1, an Elgato light, or both

I have only used it with an Opal C1 and a Key Light Mini on an Apple silicon Mac. Other Elgato lights that use the same local API may work. Light Strips use a different color format, so expect those not to.

## Install

```sh
git clone https://github.com/nilsborg/opal-control.git
cd opal-control
./build.sh --install
```

This builds the app, copies it to `/Applications` and opens it. Look for the aperture icon in the menu bar. Leave out `--install` to build into `build/` only.

macOS asks for local network access, which the app needs to reach the light. It asks for camera access when the preview opens. The build has no Apple developer signature, so macOS may ask again after a rebuild.

## Connect the light to Wi-Fi

You don't need Elgato's app for this.

1. Turn the light on and hold its power button until the Wi-Fi indicator blinks.
2. Open the Mac's Wi-Fi menu and click the light under New Accessory.
3. Choose your network in AirPort Utility and click Next.

On my Mac the first attempt failed. It worked after I turned the light off, ran `killall WiFiAgent`, turned Wi-Fi off and on, and tried again.

## Change the presets

Edit `meeting` and `presets` in [`Sources/Light.swift`](Sources/Light.swift), then run `./build.sh --install`.

## How it works

- The app finds lights with Bonjour (`_elg._tcp`) and sends JSON to `http://<light>:9123/elgato/lights`. That API has no password, so any device on your network can control the light.
- It asks CoreMediaIO every 2 seconds whether an app is using the Opal. This reads a status flag, not video.
- It sets camera controls with USB Video Class requests through IOKit.
- It has no third-party dependencies and contacts only the light and the camera.

The app ignores its own preview when it looks for calls. If a call starts while the preview is open, the light changes about 3 to 5 seconds after you close it. If you quit the app during a call, it forgets the light's earlier state.

## Test it

Quit the app first. This command tries each preset and a simulated call on the first light it finds, then restores your settings. The light will flash a few times.

```sh
"build/Opal Control.app/Contents/MacOS/OpalControl" --check
```

If you have no light nearby, run `python3 fake_light.py` in another terminal first. It pretends to be one.

## License

[MIT](LICENSE)

This project is not affiliated with Opal Camera or Elgato. Their names belong to their owners.
