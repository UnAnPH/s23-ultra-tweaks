# S23 Ultra Tweaks

**Get the features Samsung kept for newer Galaxy phones on your S23 Ultra.**

AirDrop with iPhones and Macs, Wi-Fi 7, a 6 GHz hotspot, pro camera controls, Galaxy AI extras and more. You pick them on one simple page, with a switch for each. There's nothing to flash and nothing to wipe, and a reboot puts the phone back to stock.

**[⬇️ Download the latest version](https://github.com/dtechterminal/s23-ultra-tweaks/releases/latest)** · [📖 Everything it does, in detail](docs/GUIDE.md)

**What's new:**
- **v1.8.39**: Microsoft Edge and other Chromium apps no longer make the framework restart after an apply (the apply now restarts the native zygote, `zygote_next`, and waits for it first). [All changes](CHANGELOG.md)
- **v1.8.38**: Motion Photo works again with Motion Photo extras (`photoopts`) on; it used to save only a still. [All changes](CHANGELOG.md)
- **v1.8.37**: SM-S918U on the November build (S918USQS8GZK4): AirDrop, Wi-Fi 7, charging watts, the Wi-Fi 7 icon and Hide root now work there. [All changes](CHANGELOG.md)
- **v1.8.36**: aptX HD now shows up and plays on the SM-S918B (S918BXXSAGZK4). [All changes](CHANGELOG.md)
- **v1.8.35**: SM-S918W on the November build (S918WVLS8GZK4): charging watts, the Wi-Fi 7 icon and Hide root now work there. [All changes](CHANGELOG.md)
- **v1.8.34**: New tweak `aa60`, on by default: Android Auto runs at 60 fps instead of 30 while the phone shows Always On Display. While Android Auto is connected, the AOD runs at 60 Hz instead of 30 Hz, so it uses a little more battery. New tweaks `aaextras` (YouTube stays in Android Auto; replaces the aa_extras module) and `aanewui` (Android Auto's new look, and YouTube on older car screens; experimental). [All changes](CHANGELOG.md)
- **v1.8.33**: New tweak `aptxhd`: aptX HD Bluetooth audio on the SM-S918U1 (S918U1UEU8GZIF) and SM-S918B (S918BXXSAGZK4). New experimental tweak `photoopts`: the S24's Motion Photo extras, colour enhance in document scan and portrait distortion correction. [All changes](CHANGELOG.md)
- **v1.8.32**: Colour tone, Notification highlights, 24 fps and the 10x on the SM-S918B's AGZK4 update (S918BXXSAGZK4). Notification highlights, Rambler, wearretry and uiprotect's launcher protection now hold up after a restart when the phone stays locked through the boot apply. The module page's list of what Apply changes can be collapsed. [All changes](CHANGELOG.md)
- **v1.8.31**: Hide root, colour tone, Notification highlights, 24 fps and the 10x, and AirDrop on the SM-S918U1's GZK4 update (S918U1UES8GZK4). After a module update, the page says when the old version's code is still running, and an apply restarts helpers an older version started. Rambler voice typing stays on after an apply, and `india` no longer resets the default browser at every boot. [All changes](CHANGELOG.md)
- **v1.8.30**: New tweak `uiprotect`: keeps the status bar, home screen, keyboard and system_server out of swap, so the UI stops stuttering when memory is full. [All changes](CHANGELOG.md)
- **v1.8.29**: New tweak `wifilog`: stop Qualcomm's Wi-Fi debug logger, which writes gigabytes of logs a day to storage. [All changes](CHANGELOG.md)
- **v1.8.28**: Charging speed in watts and the Wi-Fi 7 status-bar icon on the SM-S918B's AGZK4 update (S918BXXSAGZK4). [All changes](CHANGELOG.md)
- **v1.8.27**: Hide root on the Docomo SC-52D (SC52DOMS1FZK7); `wifi7` is no longer offered on the SM-S9180's GZK4 update, where it broke the connection. [All changes](CHANGELOG.md)
- **v1.8.26**: AirDrop and Wi-Fi 7 on the SM-S9180's GZK4 update. [All changes](CHANGELOG.md)
- **v1.8.25**: The Docomo SC-52D is supported without a model spoof, with AirDrop and Wi-Fi 7; the S918N's GZK3 update gets AirDrop, Wi-Fi 7, hide root and charging watts. [All changes](CHANGELOG.md)
- **v1.8.24**: AirDrop and Wi-Fi 7 now work on the S918B's AGZK4 update. [All changes](CHANGELOG.md)
- **v1.8.23**: HideKSU now works on the SM-S9180 (S9180ZHS8GZK4). [All changes](CHANGELOG.md)
- **v1.8.22**: HideKSU now works on the S918B's AGZK4 update. [All changes](CHANGELOG.md)
- **v1.8.21**: colour tone, the notification highlights page and 24 fps for the S918U1; News in Now Brief now says when your Now Brief can't show it; better bug reports for Quick Share issues. [All changes](CHANGELOG.md)
- **v1.8.20**: fewer apps closing in the background, screenshots in apps that block them, network speed in the status bar, a lighter log recorder, and fixes for applying several times in one boot. [All changes](CHANGELOG.md)
- **v1.8.19**: applies in under 25 seconds, adds USB tethering that works on a Mac and a hotspot that Macs treat like an iPhone's, and gives the page a fresh look in your wallpaper's colours. [All changes](CHANGELOG.md)

## ✨ What you get

### 📲 AirDrop with Apple devices
Send photos and files to and from iPhones, iPads and Macs, straight from Quick Share. The S23 has the same Wi-Fi chip as the S24, so it runs the same AirDrop the S24 uses.

### 📶 Faster Wi-Fi, better hotspot
- **Wi-Fi 7** with Wi-Fi 7 routers, and the Wi-Fi 7 icon in the status bar
- **6 GHz hotspot**: a faster, less crowded band for your laptop or tablet
- **USB tethering that works on a Mac**, with no driver to install
- **Your hotspot looks like an iPhone's to Macs**, so they hold off big downloads and save your data

### 📷 A more pro camera
- **Log video**, **24 fps**, **4K120 slow motion** and many more Pro video frame rates
- **Flash on the 0.6× lens**, a video **zoom rocker**, white-balance **tint**, and autofocus and exposure controls
- **Record straight to a USB-C SSD**, desqueeze **anamorphic** lenses, keep the **horizon level**, and use **Director's view** (front and back camera at once)

### 🤖 Galaxy AI and Samsung extras
- **Now Brief**, **Creative Studio** and **Call Assist** from the S24
- **Audio Eraser**: remove wind, noise or music from your videos
- **Call screening**: let the phone answer unknown callers for you
- **Notification highlights**, the S24's **Settings search**, and the Pixel's **Gemini voice typing** in Gboard

### 🎨 A nicer screen
- **Adaptive color tone**: colours follow the room light
- **Always On Display** with your lock screen wallpaper, and brightness that follows the room
- **Weather effects** on your lock screen: rain, snow, fog or sun over your own photo
- **Network speed** in the status bar

### 🔋 Battery and everyday
- **Battery health and cycle count** in Settings
- **Charging watts** on the lock screen, plus what's slowing the charge (*phone warm*, *25 W charger*…)
- **Fewer app reloads**: apps you switch back to stay open instead of starting over
- **Screenshots everywhere**: screenshots, screen recording and Circle to Search in apps that block them
- **Stop the Wi-Fi debug logger**: no more gigabytes a day of Wi-Fi debug logs written to storage
- **Smoother UI when memory is full**: the status bar, home screen and keyboard stay out of swap, so they stop stuttering when many apps are open
- **Watch battery fix**, and **louder VoIP calls**

### 📱 SIMs and carriers
- **Call recording** in the Phone app, in any region
- **5G on both SIMs at once**, and LTE-only and 5G-only network modes
- **India**: Jio/Airtel features, **Samsung Wallet India (UPI)**, and no false "R" roaming icon

### 🫥 Banking apps keep working
Root-checking apps such as CRED stop seeing root or the tweaks, with nothing injected into them.

## 🛡️ Is it safe?

- **Nothing is flashed.** The tweaks run in memory, and a reboot puts the phone back to stock. One exception, Dual SIM 5G, backs up the modem's original file first and puts it back when you turn it off.
- **Turn anything off at any time** from the same page, or remove the module.
- **It only offers what your phone can take.** Anything that doesn't fit your phone is greyed out with the reason.
- **A failed apply won't trap you in a boot loop.** If one ever stops partway, the next boot skips the tweaks once and tells you.
- **It never touches your phone's region (sales code)**, so there's no risk of a surprise factory reset.

## ✅ What you need

- A **Galaxy S23 Ultra** on **One UI 9** (Android 17). AirDrop and Wi-Fi 7 need firmware build **GZIF**; the page tells you if yours differs.
- **Root, without unlocking the bootloader:** [DFRoot](https://github.com/diabl0w/DFRoot) plus its [KernelSU app](https://github.com/diabl0w/KernelSU/releases/tag/samsung-v2.2). Install both, open DFRoot and tap **LAUNCH ROOT**.

> Rooting has side effects and you do it at your own risk.

## 📦 Install in 4 steps

1. Download the `.zip` from the **[latest release](https://github.com/dtechterminal/s23-ultra-tweaks/releases/latest)** on your phone.
2. Open **KernelSU → Modules → Install** and pick the zip.
3. **Reboot.**
4. Open **KernelSU → Modules → S23 Ultra Tweaks** and tap the page icon. Switch on what you want and tap **Apply**. Not sure what to pick? The page has a set of recommended picks.

While it applies, Wi-Fi drops for about 30 seconds and the screen goes black once while Android restarts. To get your features back by themselves after every reboot, turn on **More options → Turn features back on after a restart**.

## 🙋 Something not working?

On the module page, tap **Make a bug report** and attach the file to a [new issue](https://github.com/dtechterminal/s23-ultra-tweaks/issues). It already holds the last few hours of logs, with personal details masked.

## 📚 Learn more

- **[The full guide](docs/GUIDE.md)**: every tweak in detail, which phones and firmware each needs, how AirDrop works on an S23, undo, and known limits
- **[Changelog](CHANGELOG.md)**: what changed in each version
- **[AGENTS.md](AGENTS.md)**: a different firmware? Hand this to an AI coding agent and it can build the modules for your phone

GPL-2.0. Not affiliated with Samsung, Google, Qualcomm or Apple. AirDrop is a trademark of Apple Inc. [Legal details](docs/GUIDE.md#legal).
