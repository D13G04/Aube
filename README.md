# Aube

<img src="Aube/Resources/Assets.xcassets/AppIcon.appiconset/icon.png" width="96" alt="Aube app icon: a half sun rising over the horizon">

Aube (French for "dawn") is an iPhone app that turns your HomeKit lights into a sunrise alarm. The light starts low, rises gradually, and reaches the brightness you chose at your wake-up time.

Everything runs through Apple Home. Your home hub (HomePod or Apple TV) plays the sunrise, so the app does not need to be open. There is no server, account, subscription or third-party dependency.

The app's interface and code comments are in French.

<p align="center">
  <img src="docs/alarm-dark.png" width="30%" alt="Main screen: alarm at 07:00, light starting at 06:30, weekdays selected">
  &nbsp;
  <img src="docs/sunrise-dark.png" width="30%" alt="Sunrise preview: the sun is partly up and the light is at 38%">
  &nbsp;
  <img src="docs/settings-dark.png" width="30%" alt="Settings: days, lights, and a ceiling light that waits for sunrise">
</p>

<p align="center"><sub>The alarm, the one-minute preview and the light settings, shown with a simulated home.</sub></p>

## Features

- Choose the lights, the days, the final brightness and how long before the alarm the light starts.
- Turn a light off during the sunrise to stop it.
- Let lights that are too bright in the dark wait for sunrise, or for a set time, before joining in.
- Preview the whole sunrise in about a minute.
- Follow your iOS Sleep alarm through a Shortcuts automation, with setup steps in the app.

## Requirements

- An iPhone with iOS 18 or later
- Dimmable lights set up in Apple Home
- A home hub (HomePod or Apple TV)
- A Mac with Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you add files or edit `project.yml`

A free Apple account is enough. Apps signed with one expire after 7 days and must then be installed again from Xcode.

## Installation

1. Clone this repository.
2. Create `Config/Signature.local.xcconfig` with your own values. Git ignores this file.

   ```
   APP_ID_PREFIX = <your.prefix>
   DEVELOPMENT_TEAM = <your Apple team ID>
   ```

3. Open `Aube.xcodeproj` and run the `Aube` scheme on your iPhone.

To look around without any HomeKit devices, run a Debug build in the simulator with the `-demo` launch argument. It uses a simulated home.

## How it works

HomeKit has no built-in fade. Aube splits the sunrise into up to 20 brightness steps, each one a HomeKit scene started by a timed automation. Conditions on those automations let you stop the sunrise by turning a light off.

When you change the alarm, Aube creates and checks the new automations before removing the old ones, so a failed update leaves the previous alarm in place. It only changes or deletes scenes and automations it created.

## Known limitations

- A light that is already on at the start time prevents the sunrise from starting.
- Turning a light back on during the sunrise may resume it.
- One wake-up time applies to all selected days.

## Tests

```bash
xcodebuild test -project Aube.xcodeproj -scheme Aube \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

## Use of AI

The code was written with Claude Code, an AI coding agent. I came up with the idea, decided how the app should work, and tested it with my own lights.
