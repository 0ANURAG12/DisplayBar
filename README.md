# DisplayBar

A lightweight, 100% free native macOS menu bar app to control DDC/CI-compatible external monitors (brightness, contrast, RGB gain, Kelvin color temperature, volume, mute, input switching, and presets) on Apple Silicon Macs—built on top of [m1ddc](https://github.com/waydabber/m1ddc).

No Xcode, no subscriptions, no trial nags.

## Features
- Hardware brightness, contrast, volume, mute, and RGB gain controls
- 2700K–6500K Kelvin color temperature slider
- One-click presets (Work, Night, FPS, Movie, OLED-style deep black presets)
- Input switching (input / LG input-alt)
- Settings persistence (UserDefaults) and display detection

## Requirements
- Apple Silicon Mac (M1/M2/M3/M4), macOS 12+
- Homebrew (used to install m1ddc if not already installed)
- An external monitor with DDC/CI enabled

## Install
```bash
git clone https://github.com/0ANURAG12/DisplayBar.git
cd DisplayBar
./install.sh
```

## Credits
Powered by [waydabber/m1ddc](https://github.com/waydabber/m1ddc).
