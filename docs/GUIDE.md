# S23 Ultra Tweaks: the full guide

Every tweak, what it needs, how it works and how to undo it. For the short version, see the [README](../README.md).

The tweaks come in six categories. The module page lists them by category with a switch each, in plain words, with a search box and a set of recommended picks for a first visit. Each one works on any S23 Ultra on One UI 9 unless it says otherwise. The number in front of each is its place in the installer's menu.

## 🧩 Every tweak

### 🌐 Connectivity

- 📲 **1 · AirDrop** with iPhones, iPads and Macs: Quick Share → *Share with Apple devices*. **Tested end to end** · `airdrop`
  - Works on: One UI 9 build **GZIF** on SM-S918W, S918B, S918U1, S918U, S918N or S9180, and the S918B's **S918BXXSAGZK4** (tested on the S918W and S918B; 20 MB download)
- 📶 **2 · Wi-Fi 7 multi-link (MLO)** with Wi-Fi 7 routers. Includes AirDrop · `wifi7`
  - Works on: same as AirDrop
- 📡 **3 · 6 GHz Mobile Hotspot** (Wi-Fi 6E, 160 MHz): Mobile Hotspot → Band → 6 GHz · `hotspot6g`
- 📶 **42 · Wi-Fi 7 status icon**: on a Wi-Fi 7 (802.11be) connection the status bar shows Samsung's own Wi-Fi 7 icon instead of the Wi-Fi 6 one. The icon and drawables are already in SystemUI; this just lets `WifiRepositoryImpl` reach them. **Experimental**: it shares the patched SystemUI with Charging watts, not part of the Connectivity category pick · `wifi7icon`
  - Works on: a phone whose stock `SystemUI.apk` is one Charging watts has a patch for (checked by MD5; so far S918WVLU8GZIF's and S918BXXUAGZIF's). Picked without Charging watts it still uses Charging watts' 17 MB download, and the watts stay off
- 💻 **45 · USB tethering for Macs**: USB tethering over **CDC-NCM** instead of Samsung's RNDIS. macOS has no RNDIS driver, so a Mac can't use the S23's USB tethering; it drives NCM itself (as do Linux and Windows 11). Android's own Tethering module can tether over NCM and the S23's kernel and USB setup have it; the tweak sets Android's `tether_force_usb_functions` to NCM and names the phone's NCM interface `ncm0`, which Tethering looks for. Then use the normal switch: Settings → Connections → Mobile Hotspot and Tethering → USB tethering. While NCM is on, Samsung's switch greys out and says *USB port being used by MirrorLink* (its wording for any NCM tethering); unplug the cable to stop. The computer also sees the phone under **its own name** instead of `SAMSUNG_Android`: each apply sets the USB product string to Settings → About phone → Name (the Bluetooth name if that's empty), so macOS calls the network port e.g. *Ankur's S23 Ultra*. It shows from the next replug; after renaming the phone, apply again. **Windows:** Windows 7/8 have no NCM driver, and Windows 10 has one that often isn't picked automatically, so leave this off on PCs that tether over RNDIS. NCM runs on the CPU, not Qualcomm's hardware path RNDIS uses. The setting **stays after a reboot**; unpicking puts RNDIS back. Not picked by *all* or by category. Tested on an S918W with a Mac (macOS 27.2) · `usbncm`
  - Works on: any S23 Ultra whose USB gadget has an NCM function and whose Tethering module knows `tether_force_usb_functions` (checked on S918WVLU8GZIF, Tethering 373041100). If the module doesn't run in a boot (no root), USB tethering comes up without an address; `adb shell settings delete global tether_force_usb_functions` (no root needed) puts RNDIS back
- 🍏 **46 · Hotspot as an iPhone Personal Hotspot**: the Mobile Hotspot adds Apple's Personal Hotspot element to its beacons (vendor element OUI `00:17:F2`, type 6, the one iPhones send). A Mac then treats it as an iPhone hotspot: macOS marks the connection **expensive** and turns on **Low Data Mode**, so updates, backups and other background traffic wait. Samsung writes the hotspot's vendor elements at every hotspot start, so a small helper adds Apple's each time (see [the section below](#hotspot-as-an-iphone-personal-hotspot)). Turn the hotspot off and on once after applying (its clients drop). Not Instant Hotspot. RAM only: a reboot stops it until the apply at boot. Not picked by *all* or by category. Tested on an S918W with a Mac (macOS 27.2) · `applehotspot`
  - Works on: a firmware whose `hostapd` takes its vendor elements from `vendor.wifiap.vendorie` (checked on S918WVLU8GZIF); needs KernelSU's `resetprop`
- 🔊 **52 · aptX HD**: enables the codec Samsung disables in `isSupportedCodecSs()` (`a2dp_codec_config.cc`). The module builds a patched `libbluetooth_jni.so` from the phone's own copy after checking its exact hash. It adds `aptx_hd` to Samsung's offload list. If needed, select **aptX HD** in Developer options while connected to a compatible receiver. For hardware offload, leave Android's A2DP hardware offload enabled and Separate app sound (MultiSound) off. Unpick and apply to undo the tweak. **Experimental** · `aptxhd`
  - **At boot:** With **Turn features back on after a restart** enabled, applying aptX HD restarts the Android framework once per boot, even if it's the only tweak selected. Other tweaks that need a framework restart share that restart.
  - **SM-S918B / `S918BXXSAGZK4`:** sets aptX HD priority `4001` (stock is `-1`, which keeps aptX HD out of Bluetooth's codec list, #196) and adds `aptx_hd` to the offload list, both for this boot only. Like the U1 profile, the apply checks that Bluetooth loaded the patched library and rolls back if it didn't. Older builds saved a persistent override; the module restores the saved list before applying the temporary one. Codec registration was verified with the earlier implementation. The revised profile and receiver playback still need on-device testing.
  - **SM-S918U1 / `S918U1UEU8GZIF`:** two-byte patch (stock and patched SHA-256), aptX HD priority `4001` and Samsung offload list from #141. Both properties are temporary. With auto-apply enabled, a full reboot verified that Bluetooth loads the patched library and the BTI-031 streams at 48 kHz / 24-bit stereo with hardware offload. If Bluetooth still maps the stock library after the framework restart, the module rolls back the tweak and skips it for the rest of that boot.

### 📷 Camera

- 🎞️ **4 · Log video**: Camera → Pro video gets the LOG button (10-bit HEVC). No LUT preview: on the S24 the camera HAL draws it, and the S23's can't · `logvideo`
  - 30 MB download
- 🎬 **5 · Director's view** (front and back camera at once, hidden by One UI 9) and Super steady's **horizontal lock**, which keeps the horizon level for small tilts (up to about 20°) in the viewfinder and the recording. Not the S26's 360° lock; see [its limits](#horizontal-lock) · `camextras`
- 🌗 **6 · Camera HDR processing**: puts back the multi-frame and low-light HDR steps One UI 9 removed from the S23 ([details](findings.md)). **Untested** · `camerahdr`
  - 21 MB download
- 🕰️ **7 · 2023 ArcSoft HDR**: One UI 6's hybrid and bracketed HDR engines instead of today's. Bracketed HDR tested, hybrid HDR (ordinary daylight) **untested**. Not included when you pick the whole Camera category · `hdr2023`
  - Works on: any S23 Ultra on One UI 9; tested on S918WVLU8GZIF (28 MB download)
- 🎯 **8 · 4K auto framing** in video, as on the S24. Works on the SM-S918W (front camera, UHD with auto framing on); **reported to make the camera fail** on an S918B, so it's not included when you pick the whole Camera category · `autoframe`
- 🌈 **9 · 10-bit HDR video from the front cameras in any app** (Camera2 HLG10), as the rear cameras already allow. Samsung Camera keeps its own HDR10+. Patches a copy of the phone's own camera driver and keeps it only if a front camera then really offers 10-bit; the first apply takes about 15 s longer · `tenbit`
  - Works on: any S23 Ultra whose camera driver has the expected code (found in One UI 6 and 9 builds; tested on S918WVLU8GZIF)
- 🔦 **10 · Flash on the 0.6× ultrawide**: Photo's flash and Video's torch work on the 0.6× ultrawide lens, and Camera Assistant gets the matching wide-flash option. Two switches in `camera-feature.xml` (`SUPPORT_FLASH_IN_WIDE_LENS`, `SUPPORT_CAMERA_ASSISTANT_WIDE_FLASH_MENU`); no APK or HAL patch · `wideflash`
  - Works on: any S23 Ultra whose `camera-feature.xml` can be edited (validated on-device on an S23 Ultra)
- 🎚️ **11 · White-balance tint in Pro**: the **Tint** slider next to the colour temperature in Pro and Pro video's white balance (`SUPPORT_PRO_WHITE_BALANCE_TINT`); no APK or HAL patch · `prowbtint`
  - Works on: any S23 Ultra whose `camera-feature.xml` can be edited
- 🎥 **12 · Video zoom rocker**: the smooth zoom rocker/slider in the standard Video mode, as on newer models (`SUPPORT_VIDEO_MODE_ZOOM_ROCKER`); no APK or HAL patch · `zoomrocker`
  - Works on: any S23 Ultra whose `camera-feature.xml` can be edited
- 🎞️ **13 · Video softening**: Camera Assistant's **Video softening** (Off / Medium / High), which reduces over-sharpening in video (`CAMERA_SUPPORT_VIDEO_SOFTENING`); no APK or HAL patch · `videosoftening`
  - Works on: any S23 Ultra on One UI 9; the switch is in Camera → Settings → Camera Assistant
- 🎯 **14 · Autofocus speed and sensitivity**: Camera Assistant's **AF speed** and **AF sensitivity** controls (`CAMERA_SUPPORT_AFSPEED`, `CAMERA_SUPPORT_AFSENSITIVITY`); no APK or HAL patch · `afcontrol`
  - Works on: any S23 Ultra on One UI 9; the switches are in Camera → Settings → Camera Assistant
- 📏 **15 · Auto exposure limit**: Camera Assistant's **Auto exposure limit**, which caps how far the camera raises ISO or slows the shutter (`CAMERA_SUPPORT_AUTO_EXPOSURE_LIMIT`); no APK or HAL patch · `aelimit`
  - Works on: any S23 Ultra on One UI 9; the switch is in Camera → Settings → Camera Assistant
- 👆 **16 · Touch focus in Slow motion**: tap the viewfinder to focus while recording a slow-motion video (`SUPPORT_SLOW_MOTION_AF_DURING_RECORDING` and `CAMERA_SUPPORT_AF_DURING_SLOWMOTION_RECORDING`); no APK or HAL patch · `slowmoaf`
  - Works on: any S23 Ultra whose `camera-feature.xml` can be edited
- 💾 **17 · Record to USB-C storage**: records straight to a USB-C SSD or drive in every video mode (4K60, 4K60 21:9, 8K, FHD120), by flipping `external-storage-support` to `true` on the resolution map lines; no APK or HAL patch · `extstorage`
  - Works on: any S23 Ultra whose `camera-feature.xml` can be edited
- 🎥 **18 · Anamorphic desqueeze**: Camera Assistant's **anamorphic lens desqueeze** (1.33× / 1.55× / 2.0×) for anamorphic lenses (`SUPPORT_CAMERA_ASSISTANT_ANAMORPHIC_LENS`, `SUPPORT_CAMERA_ASSISTANT_ANAMORPHIC_LENS_HW_SCALER`); no APK or HAL patch · `anamorphic`
  - Works on: any S23 Ultra whose `camera-feature.xml` can be edited
- ⏱️ **19 · Frame-rate unlocks**: 24 fps in standard Video (FHD, UHD and 8K, rear and front); Pro video 4K 25/48/50/100/120 (120 on the Wide and Ultrawide), FHD 25/48/50/100, 8K 25 and 21:9 Cinema 25/48/50/100/120, with the **10× super tele at 25/48/50 fps** unhidden on a phone whose `SamsungCamera.apk` the patch knows; and Slow motion **4K120 / FHD120**, with the FHD240 menu entry rebuilt (`supported-mode="slow_motion"`). The 0.6×, 1× and 3× work everywhere, and 8K stays 10×-free (HAL limitation). It edits `camera-feature.xml` and binds a patched copy of `SamsungCamera.apk` (`device/files/SamsungCamera-24fps-<firmware>.patch`, made by `tools/cam24patch.py`) · `profps`
  - Works on: any S23 Ultra whose `camera-feature.xml` can be edited; the Pro rates and Slow motion are XML-only. 24 fps and the 10× need a stock Samsung Camera 17.0.00.43 the patch knows, checked by MD5 whatever the firmware name (so far S918BXXUAGZIF, S918U1UEU8GZIF, S918U1UES8GZK4 and S918WVLU8GZIF; no download needed); with a Galaxy Store Camera update or an unknown APK those two are skipped and the rest still applies. The 10× needs a patch of the build's own Camera (S918BXXUAGZIF's is shared byte for byte with S918U1UEU8GZIF's, and S918U1UES8GZK4 has its own; tested on an S918U1); it stays hidden on the S918WVLU8GZIF one; `tools/cam24patch.py` adds another APK
- 🎥 **20 · 4K60 on all lenses in Video**: keeps the 0.6×, 1×, 3× and 10× lens buttons available at UHD 60 fps in standard Video. Stock `camera-feature.xml` marks that resolution `seamless-zoom-support="false"`, so the camera drops to a remosaic crop and the lens buttons disappear; the tweak flips that one attribute in the phone's own file, the same change the camcorder-feature hook makes in the S23 Ultimate LSPosed module. No download; it is a bound copy of the stock file and is gone after a reboot. **Experimental**: reported to lose stabilization at 3× and 10× and to freeze the preview while zooming, since 4K60 has no seamless-zoom map; not part of Camera Tweaks · `uhd60lenses`
  - Works on: any S23 Ultra whose `camera-feature.xml` can be edited (the related feature tags are already true on the supported firmware).
- 🧪 **44 · Camera lab**: camera switches newer models turn on in `camera-feature.xml` that the S23's own Camera app (17.0.00.43) already has code for: **Super steady** and **Night hyperlapse** in Hyperlapse (one or the other, as on newer models), and Camera Assistant's **DOF adapter correction** (for an external depth-of-field adapter). Tested on S918U1UEU8GZIF: both Hyperlapse options record. Dual recording in Video, 120 fps on the 3× in Pro video and APV were tried and crash on the S23. A switch named in `/data/adb/s23tweaks/camlab-skip.txt` is left out. **Experimental** · `camlab`
- 📸 **53 · Motion Photo extras**: the S24's Motion Photo options on the S23's own Camera app — automatic trimming, shutter-sound timing and type, and video stabilization on Motion Photo (`CAMERA_SUPPORT_MOTIONPHOTO_*`, plus the extra `[[3,1],[3,0.5]]` capture mode and the `picture_taken`/`camera_shutter` defaults), colour enhance in document scan (`COLOR_ENHANCE` added to `CAMERA_DOCUMENTSCAN_SOLUTIONS`), and single-camera portrait distortion correction (`CAMERA_CONFIG_SINGLE_PORTRAIT_DISTORTION_CORRECTION`). No download, no APK or HAL patch: floating-feature tags only, gone after a reboot unless applied at boot. Tested on SM-S918BXXSAGZK4: the Motion Photo options, colour enhance and distortion correction appear. **Experimental** · `photoopts`
  - Works on: any S23 Ultra on One UI 9 whose `floating_feature.xml` can be edited

All ten camera tweaks added in this fork — frame-rate unlocks (24 fps, the extra Pro video rates and Slow motion 4K120), flash on the 0.6× ultrawide, white-balance tint, the Video zoom rocker, video softening, AF speed/sensitivity, auto exposure limit, touch focus in Slow motion, USB-C storage and anamorphic desqueeze — are grouped as one **Pro camera extras** switch in the module page (called Camera Tweaks before v1.8.17). They stay independent in `tweaks.sh`; all ten were tested individually and validated on an S23 Ultra. The experimental `uhd60lenses` (4K60 on all lenses) is left out of the switch.

### 🎨 Display and graphics

- 🖌️ **21 · Always On Display: lock screen wallpaper, and AOD brightness that follows the room light** · `display`
- 🌤️ **22 · Adaptive color tone**: Settings → Display, the screen's colour follows the room light · `colortone`
  - Works on: firmware S918WVLU8GZIF, S918BXXUAGZIF, S918U1UEU8GZIF or S918U1UES8GZK4 (1 MB download)
- ⚡ **23 · Vulkan rendering**: apps draw with Vulkan instead of OpenGL, as on the S24. It can make some lock screen animations stutter more, such as Samsung's stretchable clocks between AOD and the lock screen (issue #27); unpick it if you see that · `vulkan`
- 🌧️ **24 · Lock screen weather effect**: rain, snow, fog or sun animated over your own lock screen wallpaper, following Samsung Weather. Brings back the **Weather** button in the lock screen editor (Wallpaper and style → Lock screen → Weather → Done). It animates only when the weather calls for it: cloudy weather and clear nights show nothing. The editor asks Samsung AI Core before it offers Weather, and the S23 has none, so the module installs a 12 KB stub app (`com.samsung.android.aicore`, source in `src/aicorestub`) that answers just those checks; a real AI Core is left alone. It also turns Samsung's live wallpaper app back on if a debloat disabled it · `weather`
- 🔌 **41 · Charging watts**: the charging line on the lock screen, the Always On Display and the charging notification also shows the power going into the battery next to the most the current charging step allows, e.g. *63% • 27.1 / 27 W (drops at 80%)*, *63% • 10.8 / 27 W (phone warm)* or *92% • 7.2 / 20 W (tapering at 92%)*. **Why it's rarely 45 W:** with a 45 W charger the phone direct-charges in steps set by its battery table: about 37 W into the battery only below 23%, then about 31 W to 45%, 27 W to 59%, and 19–20 W after that (S918W; the battery's voltage moves these a little). The max is that step's current × the battery voltage. At the max it says where the step drops; below it, what holds it back, from the charger driver's own current limits: *phone warm* (skin temperature), *phone in use*, *battery temperature*, *battery protection*, *tapering* (the battery is near the voltage the charger holds it at), and *25 W charger* / *15 W charger* when the charger isn't the 45 W class (a multi-port charger can drop a port while another device charges). Not picked by *all* or by category · `chargewatts`
  - Works on: a phone whose stock `SystemUI.apk` is one a patch was made from, checked by MD5 whatever the firmware name: so far S918WVLU8GZIF's (MD5 `adcea3e330bb75ab20c8a3602d5a3a65`) and S918BXXUAGZIF's (MD5 `fbd2cd7e81ccce52bf1f4720f973ddb7`). The AOD part needs one of these Always On Display builds, whichever is active: the built-in 8.9.65.90 (`/system/priv-app/AODService_v80/AODService_v80.apk`) as it ships with one of those firmwares (MD5 `8765be536661cd4f6f8c2e29a6006766` on the S918W, `cb572b0e9e3fcdfd7416af8a116ff4cb` on the S918B), or the Galaxy Store update 8.9.67.3 (MD5 `ea75116a19018c6cb95a0701f506522c`). With another version, the lock screen and notification still get the watts; when the Store updates AOD again, it needs a new build. 17 MB download (it carries the built-in and the Store AOD builds). `tools/chargewatts/build.sh` builds it for another SystemUI or AOD.
- 📊 **48 · Network speed in the status bar**: Samsung's own speed meter, which shows how fast data is moving while the screen is on. SystemUI has it (`NetspeedView`) and shows it while `Settings.System network_speed` is 1 (or Good Lock QuickStar's switch is on); Settings offers that switch (Notifications → Advanced settings → Network speed) only on firmware with `SUPPORT_NETWORK_SPEED`, which most S23 firmware lacks, so the tweak sets the setting. SystemUI picks it up at once: no restart. **Stays after a reboot** until you un-pick it, which puts the setting back as it was. Not picked by *all* or by category · `netspeed`
- 🚗 **54 · Android Auto at 60 fps on Always On Display**: with the phone's own screen on Always On Display, Android Auto's car screen runs at 30 fps and feels choppy. SystemUI's AOD plugin takes one of Samsung's refresh-rate tokens (`RefreshRateMaxLimitToken:PluginAODManager`, 30 Hz), a vote that caps every display, and SurfaceFlinger then composes the car's virtual display at 30 Hz too (`dumpsys SurfaceFlinger --timestats -dump` shows `displayRefreshRate = 30 fps`). The same API has a minimum-rate token whose vote outranks the cap (`PRIORITY_REFRESH_RATE_MIN_LIMIT` over `PRIORITY_REFRESH_RATE_MAX_LIMIT` in `services.jar`). While Android Auto is connected, a small helper (`aawatch` starts it while Android Auto's car process `com.google.android.projection.gearhead:car` runs) asks Android every 2 s whether Android Auto is projecting, and while it is, holds one 60 Hz `RefreshRateMinLimitToken` (tag `s23tweaks_aa60`). Android gives the token only to the system, so the helper (`files/aahelper.dex`, source in `src/aahelper`) runs as uid 1000 through KernelSU's `su 1000`. Measured on an S918W (S918WVLU8GZIF, wired Android Auto, 800x480 at 60 fps) with a test build holding the same token, phone on AOD: SurfaceFlinger at 60 Hz instead of 30, and Google Maps' layer on the car screen at 53.1 fps instead of 28.0 while panning the map (791 frames composited in 15 s instead of 419). **The cost:** the minimum covers the phone's own screen as well, so while Android Auto is connected the AOD runs at 60 Hz instead of 30 Hz and the phone uses a little more battery; with the screen on, it doesn't drop below 60 Hz. The helper releases the token when Android Auto stops projecting; if it's killed, Android drops the token by itself. When the car process ends, the helper stays 30 s: a car process that restarts mid-drive (a new pid) finds it still running, and the token is taken again within its 2 s poll; after that the helper ends, and the next connection starts it again. Lines in `/data/adb/s23tweaks/aa60.log`. No restart. **On by default:** installing or updating the module adds it to the saved picks, and its watcher starts at every boot, with or without *Turn features back on after a restart*, so there's nothing to tap. Un-picking it and applying stops it for good (the module remembers that, also across updates); picking it again brings it back · `aa60`
  - Works on: Samsung firmware with the refresh-rate token API in `services.jar` (One UI 9 on the S23 Ultra has it), with Android Auto installed (otherwise it shows as unavailable)
- 🧭 **56 · Android Auto's new look**: turns on the redesign Google is rolling out to Android Auto from its servers: the expressive design (`ApolloFeature__expressive_enabled`) and redesigned settings (`Settings__expressive_settings_redesign_enabled`), and the new launcher and dashboard with the system theme (`CieloFeature__cielo_focus_enabled`, `use_draggable_dashboard`, `earth_enabled`, `earth_focus_enabled`, `earth_dashboard_widget_combo_enabled`, `earth_mini_dashboard_card_enabled`, `cielo_status` = `system_theme`, `earth_status` = `CAR.SYS`), plus `CradleFeature__pdk_bypass_enabled`: on head units older than Android Auto protocol 6 (a Hyundai reporting 1.0, for one), Android Auto lets video apps such as YouTube on only with that flag, which affects nothing else. Android Auto reads its flags through Play services, so these eleven go where Play services keeps overrides: its database (`phenotype.db`, linked to every experiment of Android Auto's config so a sync keeps them) and the flag snapshot Android Auto actually reads (`app_phenotype_shared/…/….pb`, found by its header; an override only in the database didn't take effect). Android Auto's other overrides aren't touched. Nothing is written when they're already set. If they change, Play services is stopped for the write, and Android Auto only after it (its car process reads the flags once, at start), unless it's connected: then the change shows at its next start. Needs AirDrop's download (its sqlite3). **Stays after a reboot** until you un-pick it, which removes the eleven. Experimental: Google can change or drop these flags in any Android Auto update. Not picked by *all* or by category · `aanewui`
  - Works on: any firmware with Android Auto installed and Play services' newer flag store (otherwise only the database is set)

### ✨ Galaxy AI and Samsung apps

- 🧠 **25 · Now Brief, Creative Studio and Call Assist** from the S24 · `galaxyai`
  - Tested on firmware S918WVLU8GZIF (219 MB download)
- 🔔 **26 · Notification highlights**: Galaxy AI moves the notifications Android thinks important to the top of the panel and summarizes long or repeated chat notifications. The S23 firmware already has the whole feature (the panel code, the Settings pages and the on-phone summarizer in `com.samsung.android.intellivoiceservice`); what it lacks is the AI version flag that switches it on, so the tweak sets that and turns both features on. Summaries run on the phone (no network) when the screen is off and the phone is idle, and need a Samsung account. The model weights are not on this phone (Samsung ships them as `com.samsung.android.offline.language.model` for `sm8650` and newer, not for the S23's `sm8550`), so the switches are on and the pipeline runs but summaries stay empty until Samsung supports this chipset. The tweak also reveals the page the build hides (Notifications → Advanced settings → Notification highlights) by binding a patched copy of the Settings APK, kept on storage, so the switches are visible (so far only for S918BXXUAGZIF's, S918U1UEU8GZIF's and S918U1UES8GZK4's Settings; on other builds the switches are set and the page stays hidden); undo un-picks the tweak · `highlights`
  - If you want actual notification summaries, see the [NotiHighlights AI alternative in AGENTS.md](../AGENTS.md) (MIT LSPosed module that sends notification text to an LLM of your choice, including a local one, in any language).
- 🔇 **27 · Audio Eraser**: Gallery → video → Edit → remove wind, noise, music or voices · `audioeraser`
  - Tested on firmware S918WVLU8GZIF (34 MB download)
- 🔎 **28 · Settings search** bar from the S24. Natural-language answers stay off: even after installing Samsung Semantic Core, its embeddings come from an NPU model built for another chip, so the S23 cannot index them · `settingssearch`
  - Tested on firmware S918WVLU8GZIF (10 MB download)
- 📞 **29 · Call screening** in the Phone app: screening, greeting, voice messages and the AI summary work. **Stays after a reboot** · `callscreen`
  - Tested on firmware S918WVLU8GZIF (3.1 GB download, about 7 GB free while it installs)
- 🗣️ **30 · Bixby barge-in**: talk over Bixby while it answers. **Untested** · `bargein`
- 🎙️ **40 · Gboard Rambler**: the Pixel 10 and 11's Gemini voice typing in Gboard, which turns natural speech into clean text, drops filler words and takes spoken edits. Gboard 18 has all of it; Google's server just keeps it off on other phones. The module sets Gboard's own local flag overrides (`shared_prefs/flag_override.xml`, which Gboard reads before the server's values), using the same flags as [PixelBoard](https://github.com/Akshayykadam/PixelBoard). Then pick it in Gboard settings → Voice typing → Dictation type → Rambler. It needs an internet connection, and Google may limit daily use. Undo: un-pick it; the file goes back as it was · `rambler`
- 📰 **43 · Now Brief news**: the News card (top stories for your SIM's country) in Now Brief. Installs Samsung News from the Galaxy Store; [why](#now-brief-news). **Stays after a reboot** (unpicking uninstalls it) · `nowbriefnews`

### 🔋 Battery and settings

- 🩺 **31 · Battery health**: Settings → Battery → Battery information shows health and cycle count · `battery`
- ⏰ **32 · Louder VoIP calls**, and the **Auto power on/off** schedule on Chinese models only: Samsung's Settings shows the schedule (General management → Reset) only when the phone's CSC country is CN *and* the flag is set (`Rune.isChinaModel()`), so on other S23s the flag alone can't bring it (issue #33) · `features`
- 🫥 **33 · HideKSU**: hides the KernelSU root manager (`me.weishu.kernelsu`) from apps, so root-aware apps like CRED stop detecting root and crashing. Nothing is injected into the apps, so their in-process tamper scans stay clean. The manager stays installed — its launcher icon, DFRoot's boot-time root and the system still see it; only third-party apps don't. Needs the KernelSU manager installed. It replaces `services.jar` with a patched copy of the phone's own, so it only runs on a phone whose stock `services.jar` is one a patch was made from (checked by MD5, whatever the firmware name): so far the SM-S918W's (S918WVLU8GZIF), the SM-S918B's on S918BXXUAGZIF (INS) and S918BXXSAGZK4, an SM-S918U1 one, and the SM-S9180's on S9180ZHS8GZK4. Applies on a framework restart. It also **hides the module's own mounts** from every user-installed app automatically (keeping them for the preinstalled Samsung apps that consume them; see [Hiding the module's mounts](#hiding-the-modules-mounts)), so mount-scanning detectors and banking apps don't see the tweaks' bind/overlay mounts · `hideksu`
- ⌚ **34 · Watch battery fix**: when a Galaxy Watch is out of reach or not answering (after a restart, before it's unlocked), Play services retries it every few seconds, all night, and drains the phone. Samsung's watch plugin asks it to stop retrying; Play services ignores that unless its flag `enable_off_retry_strategy` is on. This sets it. Needs AirDrop's download (its sqlite3). **Untested** on a real disconnect · `wearretry`
- 🧠 **47 · Fewer app reloads**: Android's memory killer stops closing background apps every few seconds, so apps you switch back to stay open. Samsung's `lmkd` kills cached apps when a memory watermark is breached *and* swap is "low". It takes free swap as the smaller of the real free swap and the reclaimable RAM × `swap_compression_ratio`, which is 1 unless set. But zram holds about 3 times the RAM it uses, so at 1 a phone with 8 GB of swap free counted as low on swap nearly all the time: on an S918W lmkd logged *low watermark is breached and swap is low (8036604kB < 4823444kB)* and killed 809 apps in a day (up to 113 an hour in use). The tweak sets lmkd's own setting to 3 and has lmkd re-read its settings, so nothing restarts. It sets the fallback property `ro.lmk.swap_compression_ratio` rather than `device_config lmkd_native swap_compression_ratio`: Google's config sync replaces that namespace whole and deleted the key within a minute of a framework restart. On the S918W lmkd killed 42 apps in the 12 minutes before it and 6 in the 13 minutes after, all of those in one moment of real memory pressure (the stricter min2x watermark); the *low watermark … swap is low* kills stopped. Lasts until a reboot (with *Turn features back on after a restart*, the boot apply sets it again); un-picking puts it back as it was. Not picked by *all* or by category · `lmkfix`
  - Works on: a phone whose `lmkd` has the `swap_compression_ratio` setting (Android 14 and later)
- 📸 **49 · Screenshots everywhere**: take screenshots, record the screen and use Circle to Search in apps that block them (banking apps, incognito tabs). It uses Android's own developer switch: while the window manager's `mDisableSecureWindows` is set, `WindowState.isSecureLocked()` says no window is secure, ahead of `FLAG_SECURE` and Knox's capture policies. The window manager takes that switch from the secure setting `disable_secure_windows` only while `ro.debuggable` is 1, so the module sets `ro.debuggable` to 1 for about a second (resetprop), flips the setting, waits for `dumpsys window` to show it on, and puts both back. Nothing is patched and nothing stays in the settings database. Video that streaming apps protect with DRM can still come out black, and while it's on, protected screens also show in the recent-apps view. Lasts until a reboot (with *Turn features back on after a restart*, the boot apply sets it again). Not picked by *all* or by category · `nosecure`
  - Works on: any firmware whose window manager has `disable_secure_windows` (otherwise it shows as unavailable); needs KernelSU's `resetprop`
- 💾 **50 · Stop the Wi-Fi debug logger**: Samsung's `/vendor/etc/init/hw/init.target.rc` starts Qualcomm's `cnss_diag` (`service vendor.cnss_diag … -q -f -t HELIUM`) at every boot, on release builds too. It writes the Wi-Fi firmware's and host driver's DEBUG logs, a line for every packet, to `/data/vendor/log/wifi/` (`cnss_fw_logs_*.txt`, `host_driver_logs_*.txt`, 30 MB files, about 220 MB kept). On an S918W it had written about 70 GB in 5.4 days (about 13 GB a day, a new file every 1–2 minutes with traffic) and used 90 minutes of CPU: flash wear and battery for logs that only a bug report reads. Wi-Fi doesn't need it. The tweak asks init to stop it (`ctl.stop vendor.cnss_diag`), checks that `init.svc.vendor.cnss_diag` reads `stopped`, and deletes the logs it left (the ramdump link stays). `cnss-daemon` (the real Wi-Fi helper) and `vendor.cnss_dumpcollector` (firmware crash dumps) aren't touched. Nothing restarts. Lasts until a reboot (with *Turn features back on after a restart*, the boot apply stops it again); un-picking starts it again. Not picked by *all* or by category · `wifilog`
  - Works on: any firmware that defines the `vendor.cnss_diag` service (otherwise it shows as unavailable)
- 🧈 **51 · Smoother UI when memory is full**: keeps the processes that are always on screen out of swap: SystemUI, the home app, the keyboard, the live wallpaper and system_server. With *Fewer app reloads* the phone keeps many apps cached and swaps a lot, and the kernel swapped the UI out as readily as cached apps: on an SM-S918B (8 GB) SystemUI had 104 MB in swap, the launcher 62 MB, Gboard 81 MB, the live wallpaper 75 MB and system_server 126 MB, and the "slow UI thread" frames were swap-in major faults (not the GPU, heat or the CPU). cgroup v2 has the memory controller, but Android leaves it off (the root `cgroup.subtree_control` is empty), so `memory.low` isn't there. The tweak turns it on for the root, `apps` and `system` groups and sets `memory.low` on the UI apps' `apps/uid_N` groups (SystemUI 500 MB, home app 300 MB, keyboard 200 MB, live wallpaper 160 MB) and on `system/uid_1000` (900 MB). The home app, keyboard and wallpaper are looked up on the phone, not hard-coded. `apps/memory.low` is kept equal to the sum of the values set: with `memory_recursiveprot` anything above it would be spread over every app, cached ones too. Android makes an app's group again when the app restarts, so a small helper (`uiwatch`) puts the values back every 15 s. `memory.low` is best-effort: under extreme pressure the kernel still reclaims it, and background apps can still be swapped out or closed. Measured live on the SM-S918B (2.5-minute app-switching run): the UI apps' major faults went from 9917/11103/2135 (SystemUI/launcher/Gboard) to 347/97/30, system_server's from 16715 to 8676, SystemUI's janky frames from 8.7% to 6.8%, and lmkd still made no kills. Not picked by *all* or by category · `uiprotect`
  - Memory is charged where it was first used, so the controller has to be on before system_server starts. With *Turn features back on after a restart*, the module's `post-fs-data.sh` turns it on before Android starts. Otherwise the first apply turns it on and restarts Android once. Only cgroup files change, which are in the kernel's memory: nothing on any partition, no property, no mount. If a boot after that early step doesn't complete, the next boot skips it until you apply `uiprotect` from the module page.
  - Sizes in MB can be changed in `/data/adb/s23tweaks/uiprotect.conf`, one `name=MB` per line (`systemui`, `launcher`, `ime`, `wallpaper`, `system`). The module's status shows each group's use, `memory.low` and swap. Lasts until a reboot (with *Turn features back on after a restart*, it's set up again at boot); un-picking stops the helper and puts every `memory.low` back to 0 (the controller stays on until a reboot, which is harmless).
  - Works on: a kernel with the cgroup v2 memory controller, where Android keeps apps in `/sys/fs/cgroup/apps` and `/sys/fs/cgroup/system` (otherwise it shows as unavailable)
- 🚙 **55 · Android Auto extras**: the separate *aa_extras* module, now part of this one. **YouTube in Android Auto:** YouTube turns its Android Auto entry (`CarLauncherActivity`) off every time its process starts unless two of its server flags are on, so Android Auto stops listing YouTube (and crashes if it opens the entry while it's off). A small helper (`s23tweaks.AaYouTube` in `files/aahelper.dex`) turns it on again with Android's package manager and `DONT_KILL_APP`, so YouTube keeps running (`pm enable` would close it): once at start, then at 0.3 to 31 s after each YouTube start. It finds the call by name, not by a transaction number, so it isn't tied to one firmware. **Logs:** three logcat captures for tracing Android Auto problems, in `/data/adb/s23tweaks/aa-logs` (the old module's `/data/adb/aa_extras_logs` is moved there): `voice.log` (the voice button and the assistant), `keys.log` (the car's key events) and `video.log` (the video modes the car offers and the one Android Auto picks; their log tags are set to verbose). Each is kept to about 1 MB plus three older files. They can hold what you said to the assistant; bug reports don't include them. On head units older than Android Auto protocol 6, Android Auto shows YouTube only with the flag `aanewui` (56) sets as well. Installing the module marks *aa_extras* for removal (it goes at the next reboot) and picks this in its place; until that reboot the old module keeps running and this waits. The watcher (`aaxwatch`) starts at every boot while it's picked. No restart; un-picking stops it (the logs stay until the module is removed). Not picked by *all* or by category · `aaextras`
  - Works on: any firmware with Android Auto installed

### 📱 Carrier

- ⏺️ **35 · Call recording** in the Samsung Phone app, on any sales code: the module decodes the phone's own carrier config and allows recording in it · `callrec`
- 🇮🇳 **36 · India carrier config** for Airtel / Jio SIMs: the **Use 5G standalone networks** switch (Settings → Connections → Mobile networks), call recording, Smart IVR, message cards and more. It also makes the phone report itself as the Indian S23 Ultra (SM-S918B / INS / country IN) so **Samsung Wallet India** (UPI, DigiLocker, transit) and the **6 GHz hotspot** work; this is a runtime change that reverts on reboot and never writes the sales code to disk (no factory-reset risk). If Samsung Wallet still shows "not supported" after applying (it can cache the earlier state), clear its storage — Settings → Apps → Samsung Wallet → Storage → **Clear data** — and reopen it. It also **stops Samsung's "Switch to \<carrier\>?" prompt** (the CID Manager dialog that keeps asking to restart and re-flash the carrier customization when the SIM's carrier doesn't match the reported sales code), which is reverted when you unpick `india` or remove the module. Works on any sales code on One UI 9. With an Indian SIM, picking the Carrier category takes this instead of call recording · `india`
- 📶 **37 · Dual SIM 5G**: 5G standalone on **both SIMs at the same time**, instead of only the SIM set for mobile data. The S23's modem can do it; Samsung's modem config allows it only on Chinese and Costa Rican networks. The module adds your SIMs' country to that list. Unlike the other tweaks this one **stays after a reboot** (it's a file in the modem's own storage); the original is backed up first and goes back when you un-pick it or remove the module · `dual5g` ([details](#dual-sim-5g))
- 📡 **38 · LTE only and 5G only** in Network mode (Settings → Connections → Mobile networks) for both SIMs. Samsung's Mobile networks screen has both options but shows them only when the carrier's features ask for them; the module adds those two flags (`CustNetworkSelMenu4=LTEONLY`, `ConfigNetworkList=_Add5gOnly`) to the phone's carrier feature file and re-encodes it. **5G only** is 5G standalone: no LTE fallback, so no signal where your carrier has no SA 5G, and calls need VoNR. Undone by un-picking it or a reboot · `nronly`
- 🧭 **39 · No national roaming (India)**: an Indian SIM on another circle's network of its own operator (an Airtel UP SIM in Karnataka, which the modem sees as 405 on 404) shows **R** and is treated as roaming, though national roaming has been free since 2017. The module marks India's network codes (404/405/406) as home for Indian SIMs, through the Phone app's carrier config override file (the one `cmd phone cc` writes on debug builds). Roaming abroad still shows. The file stays across reboots until you un-pick it or remove the module · `natroam`

Not included, because they don't work on the S23: the AI-generated weather wallpaper, which redraws the
photo for each kind of weather (its model is built only for newer NPUs; the weather effect above is a
different feature), Dual rec (can't open the S23's cameras), and two-lens or seamless-zoom
Portrait video (they crash the camera).

**Apart from `dual5g`, nothing is written to any partition.** Every change is a kernel module load, an overlay, a bind mount or a runtime setting. The files behind them stay on storage in `/data/adb/s23tweaks`, so they use no RAM. A reboot puts the phone back to stock, and then the tweaks re-apply by themselves (see [After a reboot](#after-a-reboot)). The exceptions: the Google Play services flag overrides that `airdrop` adds, the camera setting that shows Director's view (`camextras`), Samsung Language Core, which `callscreen` installs as an app update, and the AI Core stub app that `weather` installs (see [Undo](#undo)). `dual5g` edits one policy file inside the modem, which the modem keeps on its own storage; see [Dual SIM 5G](#dual-sim-5g) for its backup and undo.

**Different firmware?** Point your AI coding agent at [AGENTS.md](../AGENTS.md) and it can build the kernel modules for your phone (see [Other firmware](#other-firmware-let-your-ai-agent-build-it)).

<a id="before-you-start"></a>

## ✅ Before you start

You need:

1. **A Galaxy S23 Ultra** on One UI 9.
2. **Root, from two apps:**
   - **DFRoot** (by diabl0w): [github.com/diabl0w/DFRoot](https://github.com/diabl0w/DFRoot). It roots the stock, locked-bootloader firmware at runtime by loading KernelSU, and does it again by itself at every boot.
   - **KernelSU manager, Samsung build `samsung-v2.2`**: [its samsung-v2.2 release](https://github.com/diabl0w/KernelSU/releases/tag/samsung-v2.2). DFRoot needs it installed to load root.

   Install both APKs, open DFRoot and tap **LAUNCH ROOT** once.
3. **Optional, only for the `adb` commands in this README:** a computer (macOS or Linux) with [Android platform-tools](https://developer.android.com/tools/releases/platform-tools) (`adb`), a USB cable, and **USB debugging** on (Settings → About phone → Software information → tap *Build number* 7 times, then Settings → Developer options → *USB debugging*). Run `adb devices` once and accept the prompt on the phone, then in KernelSU → **Superuser** allow **Shell**.

> Root has side effects. Some apps with anti-tamper checks refuse to run while the KernelSU manager app is installed (for example CRED in India). You do this at your own risk.

<a id="install"></a>

## 📦 Install

1. On the phone, download the `s23-ultra-tweaks-v….zip` file from the [latest release](https://github.com/dtechterminal/s23-ultra-tweaks/releases/latest).
2. Open **KernelSU** → **Modules** → **Install** and pick the zip. It checks that this is an S23 Ultra and whether the AirDrop files match your firmware.
3. **Reboot.** DFRoot roots the phone by itself during boot and KernelSU activates the module.
4. Open **KernelSU** → **Modules** → **S23 Ultra Tweaks** → the page icon. Switch on the features you want and tap **Apply**. To have them come back after every reboot, open **More options** and switch on **Turn features back on after a restart**.

The page greys out tweaks your phone can't take and says why. During the apply, Wi-Fi drops for ~30 s (AirDrop and Wi-Fi 7; if you had Wi-Fi off, it's off again afterwards), and the screen goes black for ~20 s while Android restarts. A running Mobile Hotspot stops with that restart (and with the AirDrop/Wi-Fi 7 driver swap when it runs): turn it on again afterwards. Android restarts only when something it reads at start has changed, so applying the same picks again in the same boot usually skips it. The page closes during that; a notification says how the apply ended, and the page shows the result when you reopen it: what's on, and why anything isn't. The module's action button (▶) re-applies your saved picks.

To remove it: KernelSU → Modules → S23 Ultra Tweaks → Remove, then reboot.

### After a reboot

With **Turn features back on after a restart** on, there's nothing to do:

1. DFRoot roots the phone by itself during boot (its boot receiver runs the same exploit as **LAUNCH ROOT**).
2. KernelSU then starts the module, which re-applies your saved picks.
3. About a minute after boot, the tweaks re-apply: Wi-Fi drops for ~30 s and the screen goes black for ~20 s once. A notification says when they're on.

A fail-safe prevents boot loops. If a boot's apply never finished (the phone rebooted in the middle), or the Wi-Fi firmware crashed, the next boot skips the tweaks once and a notification says why. Reboot again or tap **Apply** on the module page to bring them back. Charging watts and the Wi-Fi 7 icon have a check of their own: if SystemUI doesn't stay up with the patched copy, the apply takes it off again and says so, and the apply at boot leaves it off until you apply from the module page.

If DFRoot didn't root the phone at boot (no notification after a few minutes), open DFRoot and tap **LAUNCH ROOT**. The tweaks then apply by themselves.

**Don't want root at every boot?** In DFRoot's settings, turn off **Start at Boot**. The phone then boots stock, with no KernelSU loaded, until you tap **LAUNCH ROOT**. With **Turn features back on after a restart** on, the tweaks apply by themselves a minute after you tap it. So you get root, and the tweaks, only when you ask for them.

Without **Turn features back on after a restart**, tap the module's action button (▶) after each reboot to re-apply your saved picks.

To turn it off later, switch off **Turn features back on after a restart** (module page → More options), or:

```sh
adb shell su -c "sh /data/adb/modules/s23_ultra_tweaks/tweaks.sh autostart off"
```

### Using AirDrop

1. On the iPhone/Mac: Control Center → AirDrop → **Everyone for 10 minutes**, and keep it unlocked and close by.
2. On the S23: share a photo → **Quick Share** → **Share with Apple devices**. Apple devices show up in the list.

The S23's Wi-Fi briefly disconnects while Quick Share is looking for Apple devices. The S24 does the same.

**Connect the S23 to 2.4 GHz Wi-Fi if Apple devices take a minute to appear, or sometimes never do.** On 5 GHz, Mosey drops Wi-Fi when its AirDrop link starts (`Disconnect Wi-Fi because STA and mosey are running on the same band`), Wi-Fi reconnects, and Mosey restarts the link, again and again; the phone keeps disappearing from the iPhone between restarts. Seen with the router on 5745 MHz (channel 149, the channel AWDL uses): `mosey0` was rebuilt 4 times in a minute. On 2.4 GHz (2442 MHz) there were no Wi-Fi drops, and the phone showed up and received at once.

If no Apple device shows up after the first apply, Play services may not have picked up its flags yet. On an S918B it started offering Apple devices only after being restarted some minutes later: `adb shell su -c 'am force-stop com.google.android.gms'`, then open Quick Share again.

<a id="how-airdrop-works-on-an-s23"></a>

## 🍏 How AirDrop works on an S23

Samsung's S24-and-newer phones do AirDrop through Google's **Mosey** stack. The phone runs Apple's peer-to-peer Wi-Fi protocol (AWDL) itself, using a Qualcomm firmware feature called *Wondertap*. The S23 Ultra has the same Wi-Fi chip as the S24 Ultra (Qualcomm WCN7850), but its firmware, driver and system image leave all of this out. The `airdrop` tweak adds the S24 pieces at runtime:

1. **S24 Wi-Fi driver** (`kiwi_v2.ko`): Samsung's GPL source for the S24 Ultra's qcacld-3.0 driver with Wondertap, built against the S23 kernel. The patches are in `src/qcacld-patch`; they cover the S23's older cnss2 platform driver and a CFI function-type mismatch.
2. **S24 Wi-Fi firmware** (`amss20.bin`, `phy_ucode20.elf`, `regdb.bin`) in an overlay. The S23's own board file stays.
3. **`mhifix.ko`**: cnss2 sizes its firmware-download buffers for the boot-time firmware, and loading the bigger S24 image would crash the kernel. mhifix frees those buffers first.
4. **`bwfix.ko`**: when AirDrop starts, the S24 firmware asks for a PCIe Gen3 link. The S23's PCIe root port tops out at Gen2, so the request is refused, and the firmware crashes on the refusal. bwfix sets Gen2 and acknowledges.
5. **`wonder.ko`**: Google's virtual Wi-Fi driver that Mosey drives, with small S23 patches (`src/wonder-patch`).
6. **Mosey**: `MoseyApp.apk`, `mosey_server` and `libmosey_daemon_ffi.so` from the S24 Ultra system image, added to `/system_ext` in an overlay. `moseyrun` starts the daemon as uid `system` with only `NET_ADMIN`/`NET_RAW`, the same way the S24's init script does.
7. **Play services**: three Nearby flags (`45704091`, `45723015`, and `sharing_package_whitelist_check_bypass` for Play services 26.46+) that make Play services hand AirDrop to Mosey, set as local overrides.

A watchdog script also runs. If the Wi-Fi firmware ever crashes, it saves the kernel log and reboots cleanly. Without it, the S24 driver's recovery leaves the phone to hard-reset about a minute later.

<a id="reporting-a-problem"></a>

## 🐞 Reporting a problem

Module page → **Make a bug report** (under "Something not working?"). It saves one text file in Download and offers to copy its first part
(everything before the recorded log, small enough for an issue). Attach the file in a
[new issue](https://github.com/dtechterminal/s23-ultra-tweaks/issues) (or paste the copied part and attach the file
for the rest), with what you expected and what happened. Without the module page:

```sh
# prints the report file's path
adb shell su -c "sh /data/adb/modules/s23_ultra_tweaks/tweaks.sh report"
```

**Something doesn't work?** Right after it fails (within a few hours), open the module page → **Make a bug report** and attach the file to your issue. The module keeps a log of the last few hours: AirDrop, Quick Share and Nearby lines, Android's warnings and errors, Wi-Fi and Samsung Wallet warnings, crashes, and the kernel's Wi-Fi lines. So the report already shows what happened, including how far the last AirDrop share got. Personal data is masked. The recorder runs from boot when you have saved picks; to turn it off, `adb shell su -c touch /data/adb/s23tweaks/no-recorder` (delete the file to turn it back on). The report then has no recorded log.

**AirDrop doesn't find the Apple device or doesn't send?** The bug report is enough. Status → **Record an AirDrop test** adds a before/after snapshot of one attempt if asked for: it records 90 seconds of logs while you try one share, says which stage the share reached, and saves the log in Download. Without the module page: `adb shell su -c "sh /data/adb/modules/s23_ultra_tweaks/tweaks.sh airdrop-test 90"`, then share within the 90 seconds.

The report has the phone model, firmware, kernel and app versions, which tweaks are on and why any
aren't offered, the camera and feature settings the tweaks change (and what the phone had before),
the files the module mounts, the last apply and boot logs, and summaries of recent crashes. It leaves
out the serial number, email addresses, MAC addresses and long numbers such as the IMEI.

<a id="status-and-logs"></a>

## 📋 Status and logs

The module page shows all of this. From a computer:

```sh
adb shell su -c "sh /data/adb/modules/s23_ultra_tweaks/tweaks.sh status"
adb shell su -c "cat /data/adb/s23tweaks/tweaks.log"
# automatic applies at boot
adb shell su -c "cat /data/adb/s23tweaks/boot.log"
# AirDrop's helpers (the Mosey daemon's restarts, the stuck-network watcher)
adb shell su -c "cat /data/adb/s23tweaks/airdrop.log"
# aa60's helper (Android Auto connected and disconnected, the 60 Hz minimum held and released)
adb shell su -c "cat /data/adb/s23tweaks/aa60.log"
# aaextras' watcher (YouTube's Android Auto entry turned back on), and its Android Auto captures
adb shell su -c "cat /data/adb/s23tweaks/aaextras.log; ls -l /data/adb/s23tweaks/aa-logs"
```

When a helper daemon your picks need isn't running (`hideksu`'s mount hider, AirDrop's Mosey daemon, watcher or crash guard, `aa60`'s and `aaextras`' Android Auto watchers, the log recorder), the module page and the status say so; apply again to start it.

<a id="wi-fi-7-multi-link-mlo"></a>

## 📶 Wi-Fi 7 multi-link (MLO)

The S23 Ultra's chip (WCN7850) does Wi-Fi 7, including multi-link operation (MLO): one connection to a Wi-Fi 7 router over two bands at once. The S23's software only does part of it. Its `wpa_supplicant` has no 802.11be/MLO code, and its driver config leaves MLO off. `wifi7` builds on the `airdrop` driver, whose S24 source has MLO built in:

- **S24 `wpa_supplicant`** bind-mounted over the S23's. It speaks the same Samsung HAL extensions and needs one library the S23 vendor image lacks (`android.hardware.wifi.supplicant-V2-ndk.so`), which is added to `/vendor/lib64` with a read-only RAM overlay.
- **Driver config:** the S23's own `WCNSS_qcom_cfg.ini` plus the S24's four MLO lines (`mlo_support_link_num=2`, `mlo_5gl_5gh_mlsr=1`, `oem_eht_mlo_crypto_bitmap=0`, `epcs_support_enable=1`).

If Wi-Fi doesn't come up with the S24 supplicant, the tweak switches back to the S23's and carries on without MLO. If the S24 driver itself doesn't bring Wi-Fi up with these settings (seen on a custom kernel, issue #21), `airdrop` drops all of `wifi7` for that boot, reloads the driver and carries on, so AirDrop still works.

Tested so far: Wi-Fi runs and connects normally with the S24 supplicant, and the driver's MLO code checks each network it joins. A multi-link connection itself hasn't been tested yet; that needs a Wi-Fi 7 router with MLO on. With one, Settings → Wi-Fi → (network) should show Wi-Fi 7, and `adb shell cmd wifi status` shows `MLO Link Id`s.

### Wi-Fi 7 mode page

One UI has a **Wi-Fi 7 mode** page (an on/off switch and *Maximum multi link count*). On the S23 its menu entry is hard-coded as unsupported, so it never shows up. The page itself works. To open it:

```sh
adb shell su -c "sh /data/adb/modules/s23_ultra_tweaks/tweaks.sh wifi7page"
```

The switch stores `Settings.Secure sec_wifi_7_mode_enabled` (default 1 = on). Samsung's Wi-Fi service applies a change at the next Wi-Fi disconnect. It switches Wi-Fi 7 off anyway in countries on Samsung's blocklist.

<a id="6-ghz-hotspot"></a>

## 📡 6 GHz hotspot

The S23 Ultra's Wi-Fi chip and its stock `hostapd` run a 6 GHz hotspot fine (tested: channel 1, 5975 MHz, 160 MHz wide, with an iPhone connected). Samsung's Settings only offers the 6 GHz band when the firmware's CSC country is on a hard-coded list (`SemWifiApServiceImpl.isRegionFor6GCountry`). For most S23 firmware it isn't: Canada, for example, needs a phone that launched with Android 15. `hotspot6g` turns on Samsung's own debug override for that check (`vendor.wifiap.6gbandcountry=1`) instead of changing the country. `system_server` only honours it when `ro.product_ship` is `false` at the moment it starts, so the module sets that briefly, restarts the framework (the screen goes black for about 30 s), checks that 6 GHz is offered, and puts `ro.product_ship` back. Runtime properties only, reverting on reboot; the sales code and the country aren't touched, so **Samsung Wallet keeps working**.

- The hotspot's security must be **WPA3** on 6 GHz (Settings switches it for you).
- Transmit power and channels still follow the regulatory country the Wi-Fi driver detects.
- Until the next reboot, Samsung's extra debug logging is on in the apps that started during the restart (logcat only).
- v1.3.3 and earlier set the CSC country to `IN` instead. On a non-Indian model that made Samsung's servers refuse the phone, and Samsung Wallet showed "there's a problem with Google Play services". After updating and rebooting, clear Samsung Wallet's storage (Settings → Apps → Samsung Wallet → Storage → **Clear data**) if it still won't open.

The hotspot can't do Wi-Fi 7 (802.11be): neither the S23's nor the S24's `hostapd` is built with it.

<a id="hotspot-as-an-iphone-personal-hotspot"></a>

## 🍏 Hotspot as an iPhone Personal Hotspot

macOS decides a Wi-Fi network is an iPhone's Personal Hotspot from one vendor element in its beacons and probe responses: Apple's iOS element, OUI `00:17:F2`, type 6. Checked on macOS 27.2.1 by reading the system's own code: `IO80211.framework` (`Apple80211ParseAppleiOSIE`) stores it in the scan record as `IOS_IE`, CoreWiFi's `isPersonalHotspot` is just "the record has `IOS_IE`", `-[CWFScanResult isMetered]` is true for a Personal Hotspot, and configd marks Wi-Fi expensive (and turns on Low Data Mode) when the current network is metered. The element's records: feature flags (bit 0: no Wake on Wireless), the iPhone's Bluetooth address, NAN hotspot info. Nothing in it carries battery or signal: those, and listing the phone while its hotspot is off, are **Instant Hotspot**, which runs over Bluetooth between devices on the same Apple Account and isn't something an Android phone can join. `applehotspot` sends `DD0A0017F206010103010000` (one feature record, flags `01 00 00`).

Samsung's `hostapd` writes `vendor_elements=` from the property `vendor.wifiap.vendorie`, ignoring the vendor elements Android's `SoftApConfiguration` passes, and Samsung's framework sets that property at every hotspot start (its own element, `00:16:32`, and Microsoft's network cost element, which Windows reads as metered). The helper waits on the property with `resetprop -w` (no polling) and adds Apple's element each time, before `hostapd` reads it. `status` shows `apple ph:` and whether the running hotspot sends it (`grep vendor_elements /data/vendor/wifi/hostapd/hostapd_swlan0.conf` shows it too).

USB tethering (`usbncm`) can't be marked expensive the same way: macOS only does that for Apple's own iPhone USB driver (`AppleUSBEthernetHost`), Bluetooth PAN and WWAN interfaces, and ignores the phone's `ANDROID_METERED` DHCP option.

<a id="display-log-video-and-vulkan"></a>

<a id="horizontal-lock"></a>

## 🎬 Horizontal lock

Camera → Video → Super steady (the running-person icon) → **Super steady with horizontal lock**.

The S23's Qualcomm stabilizer has horizon levelling built in, but the S23 never shipped the feature: Samsung's driver never switches it on, and the camera tuning caps the correction at 8°. `camextras` patches copies of the four EIS libraries (node and stabilizer, for the recording and for the viewfinder) to switch levelling on in this mode and raise the cap to 30°. The copies are bound from storage, and each patch is found by its instructions, so other builds with the same code get it too.

What it does and doesn't do, measured on the phone (gyroscope against the recorded video):

- **Levels small tilts.** Up to about 20° the horizon stays level, in the viewfinder and the recording. Before, the picture turned with the phone.
- **About 20° at most.** Super steady keeps about 20% of the image as spare crop margin, and rotating the picture uses it up. Past about 20° the rest of the tilt shows. There are no black corners: the stabilizer stops at the edge of its margin.
- **Not 360°.** The Galaxy S26's horizontal lock levels through a full turn because it crops the picture much tighter. The S23 would need its crop margin raised to about 100%, which this tweak doesn't do. Qualcomm's levelling also snaps to the nearest 90° orientation, so if you turn the phone further, the picture turns with it.
- **Trails quick moves.** The correction is smoothed, so fast twists show briefly before the picture settles.
- **Ultrawide only.** Super steady normally records with the ultrawide (0.6×). If it switches to the main 1× camera, the margin is too small for levelling to show.

## 🎨 Display, Log video and Vulkan

- **Always On Display**: *Lock screen and AOD → Always On Display* gets *Show Lock screen wallpaper*. *Erase background* only works with a photo wallpaper whose subject was cut out by the wallpaper editor (a "layered" wallpaper), not with the AI weather wallpaper.
  - **AOD brightness**: the S23 ships the AOD's light-sensor brightness table empty, so the AOD sits at its minimum in any light (the AOD app logs `getBrightnessValues not matched!`). The tweak adds the S24 Ultra's table (2 nits in the dark up to 490 nits above 3000 lux) with a small framework overlay (`files/aodbright.apk`, source in `src/aodbright`), layered onto `/product/overlay` in memory; the framework restarts once. Nothing is written to the phone, and it's gone after a reboot without the tweak.
- **Log video**: in *Pro video*, tap **LOG** at the top. The S23's camera already records 10-bit; the tweak only turns on Samsung's switches for it.
- **Vulkan**: Samsung's renderer ignores the S24's `ro.hwui.use_vulkan`; the tweak sets `debug.hwui.renderer=skiavk`. Check with `adb shell dumpsys gfxinfo com.android.systemui | grep Pipeline` (should say `Skia (Vulkan)`).

<a id="downloaded-tweaks-camerahdr-hdr2023-audioeraser-colortone-galaxyai-settingssearch"></a>

## ⬇️ Downloaded tweaks: camerahdr, hdr2023, audioeraser, colortone, galaxyai, settingssearch

These need files from Samsung firmware (from the S24's for the last three, and from the S23's own One UI 6
firmware for `camerahdr` and `hdr2023`). Each one is a separate file in the GitHub release `payloads-S918WVLU8GZIF`,
downloaded by the phone only when you pick that tweak. Its SHA-256 is pinned in `device/tweaks.sh`, and
it's kept in `/data/adb/s23tweaks/payload/` so it isn't downloaded again. A download that breaks off is carried on
from where it stopped, in the same apply or the next.

- **camerahdr** (untested): One UI 9 dropped the S23's ArcSoft multi-frame HDR and low-light HDR steps.
  The camera app still has them and, without them, runs a pass-through step that leaves the photo
  unprocessed. The tweak adds back the One UI 6 libraries and their entries in the camera's processing
  list. Details and how to check it: [docs/findings.md](findings.md).
- **hdr2023**: binds the One UI 6 (2023) builds of the ArcSoft hybrid HDR and bracketed HDR engines and
  their Samsung wrappers over today's four libraries in `/system/lib64` (each checked by MD5 before use).
  For anyone who prefers the older HDR look; pick it by number.
- **audioeraser**: the S23's video editor engine was built without the audio scanner. The tweak swaps in
  the S24 engine and adds its sound-separation libraries and two models.
- **colortone**: Samsung compiled the S23's Settings to hide the switch. The tweak patches one byte in
  a patched copy of Settings, kept on storage (`device/files/SecSettings-ead-<firmware>.patch`, checked by MD5; `tools/eadpatch.py` makes one for another firmware's Settings app) and adds the S24's
  colour-tone service.
- **galaxyai**: binds the S24 builds of the three apps over the S23's. While it's on, it replaces any
  Galaxy Store update of Personal Data Intelligence; after a reboot without it, Galaxy Store offers the
  update again.
- **settingssearch**: binds the S24's Settings search app (same Samsung signature) over the S23's. The
  new search bar shows; natural-language answers stay off. They need the separate Samsung Semantic Core
  app (`com.samsung.android.ssco`), which the S23 doesn't ship. Installing it does unlock the feature
  gate, but its embeddings come from an NPU model compiled for a different chip (SM8650 or Exynos), so
  indexing never finishes on the S23 and there is no CPU fallback. Only an SM8550 build of Semantic Core
  would help; none is published. See AGENTS.md → Known dead ends.

<a id="call-screening"></a>

## 📞 Call screening

The Phone app's Call screening needs Samsung Language Core. The S23 firmware doesn't have it, and
Galaxy Store refuses the S23 ("not compatible", 9908). `callscreen` installs it (version 4.0.01.24,
signed by Samsung) as an ordinary app.

- **What works:** the Call screening switch, *Screen call* on incoming calls, the greeting read to the
  caller, recording the caller's voice message, and the AI summary of the call. The summary needs this
  exact build, 4.0.01.24 (the one on APKMirror, MD5 `994620f3071706391d17ff132ea16c42`), which is the
  one `callscreen` installs. An earlier test with another Language Core build failed with "Something
  went wrong while summarizing this call".
- **Not tested yet:** the AI replies to the caller.
- **Installing it yourself:** if `callscreen` can't install it, download Samsung Language Core
  4.0.01.24 from APKMirror and install it like any APK.
- **A 3.1 GB download.** GitHub caps a release file at 2 GB, so the phone downloads Language Core in
  two parts, checks each against its SHA-256, joins them, checks the APK's MD5, installs it and
  deletes the download. It needs about 7 GB free while it does this; use Wi-Fi. A download that breaks off
  carries on from where it stopped at the next apply.
- **It stays after a reboot**, unlike the other tweaks. Remove it with
  `adb shell pm uninstall com.samsung.android.offline.languagemodel`.

<a id="now-brief-news"></a>

## 📰 Now Brief news and Audio Brief

Now Brief fetches its News card only when all of these hold:

- **Samsung News** (`com.samsung.android.app.spage`) is installed and not turned off. The S23 firmware
  doesn't ship it, so News never appears.
- The phone is online.
- The SIM's country is on Samsung's list. The list comes from `news.ureca-lab.com/ai-brief/supported-country`
  and has 110 countries, India, Canada, the US, the UK and most of Europe among them.
- You've accepted **Top news** in *Now Brief settings > Share personal information*. Without that
  consent the card stays empty, even when everything above holds (reported on Now Brief 7.4.02.1, #96).

`nowbriefnews` installs Samsung News from the Galaxy Store, the same file the Store would install, with
the Store as its installer so the Store keeps it updated. It keeps the app only if it has the same
Samsung signature as Now Brief. Nothing in Now Brief is changed or patched. Tested on an S918W (Indian
SIM): Now Brief logged `[News] isNewsSupported: true` and showed five top stories.

- **Now Brief 7.4 and newer don't show News with this tweak (#96).** That test used the Now Brief that
  `galaxyai` binds (7.3.30.13). Now Brief 7.4 (a Galaxy Store update, which runs instead of the bound
  copy) also needs its `SUPPORT_TABOOLA_NEWS_CARD` switch, and that switch is on only with
  `COMMON_CONFIG_AI_VERSION` 20271 or higher. The module sets 20263 and won't raise it: the value is read
  by every app, and a user who set 20271 got crashes and a reboot. So on 7.4 the card, its consent screen
  and the News custom card stay hidden, while the module's status still shows `nowbriefnews` as on. One
  thing to try (untested): *Settings > Apps > Now Brief > ⋮ > Uninstall updates*, then reboot, so the
  `galaxyai` build runs again.
- **Ad blockers:** on 7.4 the News card comes from Taboola. A hosts-based blocker has to allow
  `api.taboola.com`, `images.taboola.com` and `cdn.taboola.com`. Otherwise Now Brief can't map the
  country (`getAccountName: unsupported country=…`) and the card stays empty (reported on #96).

- **Audio Brief needs no tweak.** It's a Now Brief setting: *Now Brief settings > Show Audio Brief
  button*, off by default. Now Brief shows that setting only when Galaxy AI supports the phone's
  language with a voice; on other languages it can't read the brief aloud anyway.
- **If Now Brief itself is off** (Settings > Apps > Now Brief), the module says so and leaves it off.
- **It stays after a reboot.** Unpicking `nowbriefnews` uninstalls Samsung News if the module installed it.
- **Installing it yourself** works too: Galaxy Store > Samsung News.

<a id="hiding-the-modules-mounts"></a>

## 🫥 Hiding the module's mounts

Every tweak is applied by bind- and overlay-mounting files into init's mount namespace, so the changes
are visible to the whole system. A side effect is that **every app inherits those mounts**, and an app
that scans `/proc/self/mountinfo` (root detectors, some banking apps) sees the module's bind/overlay
mounts and flags the device as modified — even though the files themselves are stock Samsung files.

`hideksu` hides those mounts automatically. It ships `files/hidemnt`, a small native daemon that watches
app spawns (through the kernel's process-event connector) and, the moment an app starts, enters **only
that app's** mount namespace and detaches the module's mounts there. The system and every other app keep
seeing the mounts, so nothing breaks. It is namespace-local and leaves no trace in the app: no code is
injected, and the files it would have seen are simply the stock ones.

- **Which apps, by default:** it hides the mounts from **every user-installed app** (the banking apps and
  root detectors that have no business seeing them) and **keeps them for every preinstalled system/Samsung
  app** (Camera, Gallery, Settings, the Galaxy AI apps …) — the only apps that actually consume the
  tweaks. The split is by install origin (the app's `FLAG_SYSTEM`), which stays set even on a system app
  updated through the Galaxy Store, so updated consumers are kept too. Samsung's own apps installed from
  the Galaxy Store (`com.samsung.*`, `com.sec.*`: Voice Recorder, Samsung Health, …) are kept as well. The
  list of system apps comes from the package manager at each apply. You don't have to list anything.
- **Overrides:** `/data/adb/s23tweaks/hide-apps.txt` (created on first apply) fine-tunes the default, one
  package per line (`#` starts a comment): a plain `com.example.app` **force-hides** a system app, and a
  leading-dash `-com.example.app` **force-keeps** a user-installed one. The daemon reloads the file when
  it changes — no re-apply needed.
- **Why not just use KernelSU's umount:** KernelSU's built-in "umount modules" strips the mounts from
  *every* non-root app at launch, which also hides them from the Samsung apps that need them and silently
  turns those tweaks off. Hiding by install origin protects every bank/detector automatically while never
  touching a consumer, because no consumer is ever user-installed.
- **Scope:** this hides the module's mounts only. The KernelSU manager app is hidden separately by the
  patched `services.jar` (above). Together they clear mount- and package-based detection; verified against
  Native Detector 7.7.0, which went from flagging suspicious/inconsistent mounts to "The Environment is
  normal".
- It leaves a Chromium browser's GPU process (`<package>:privileged_processN`: Brave, Edge, Vivaldi …)
  alone: without the `/system/lib64` and `/vendor/lib64` overlays the Adreno driver refuses its OpenGL ES
  3.0 context and the browser quits at launch. That process runs Chromium's code, not the app's, so
  nothing in it checks for root; the browser's own processes are still hidden from.
- It never detaches anything in init's own mount namespace. Some app processes share it (Chrome's app
  zygote does), and a detach there would remove the tweaks for the whole phone.
- It runs only while `hideksu` is on.

<a id="dual-sim-5g"></a>

## 📶 Dual SIM 5G

With two SIMs, the S23 Ultra normally gives 5G standalone (SA) only to the SIM picked for mobile data;
the other one drops to LTE, and they swap within a second when you change the data SIM. That isn't the
hardware: the modem (Snapdragon X70) supports 5G on both SIMs in dual standby ("5G+5G DSDS"), and
Android already asks it for 5G on both. The modem's own policy files decide:

- `/policyman/device_config.xml`: `<msim_config mode="5G_PLUS_5G" list="msim_plmns"/>`, so 5G+5G applies only on the networks in `msim_plmns`;
- `/policyman/global_defines.xml`: Samsung's `msim_plmns` is `460-* 712-*`, China and Costa Rica only;
- everywhere else the modem runs 5G+4G, and `/policyman/disable_sa_ndds.xml` removes the SA bands from the SIM that isn't the data SIM.

`dual5g` adds your SIMs' mobile country codes to `msim_plmns`: it reads them from the SIMs (and the
networks they're on) at each apply, adding all of a country's codes where it has several (India 404, 405,
406; the US 310–316; Japan 440, 441; the UK 234, 235). It only adds; what's already listed stays. The
file lives in the modem's storage (EFS), which the module reaches with its own small tool
(`files/efstool`, source in `src/efstool`) through the phone's stock `diag_socket_log` — no computer,
nothing flashed. The modem only reads the file when it starts, so after a change the module restarts
just the modem (about 15 seconds without signal, no phone reboot). At later boots, when the list already
has your country, nothing is written and the modem isn't restarted.

**Backups, before anything is changed:**

- the original file (and the two related policy files, for reference) goes to `/data/adb/s23tweaks/dual5g/stock/` once, before the first write, and is never overwritten;
- a copy of it, with a README, goes to **Download/s23tweaks-modem-backup/** on the phone, where you can see it and copy it off;
- every write also saves the file it replaces as `/data/adb/s23tweaks/dual5g/before-<date>.xml`;
- each write is read back from the modem and compared; if it doesn't match, the previous file is written back.

**Undo:** un-pick `dual5g` and apply, or remove the module: the original file goes back and the modem
restarts. By hand:

```sh
adb shell su -c "sh /data/adb/modules/s23_ultra_tweaks/tweaks.sh dual5g-restore"
```

Without the module at all, the service menu rewrites the modem's stock config: dial `*#27663368378#` →
ETC → MCFG → **MCFG HW & SW RELOAD**. A firmware update can also reset the list; the next apply adds
your country again.

Whether a SIM shows 5G still depends on its coverage where you are. Tested on an SM-S918W with Airtel
(data) and Jio: before, the standby SIM was never on SA; after, it stayed on SA while Airtel had data,
and both were on SA (and VoNR) at once.

<a id="undo"></a>

## ↩️ Undo

**Without removing the module:** un-pick the tweak and apply; with nothing left picked, the button says **Apply
with nothing picked**. That undoes the tweaks that stay after a reboot (such as `dual5g`, `nowbriefnews`, `natroam`,
`rambler`, `usbncm` and `aanewui`), except Call screening's Language Core, the Director's view setting and AirDrop's Play services flags,
which go only when the module is removed (the flags also with `tweaks.sh unflag`). What's mounted stays until the
next reboot.

**Remove the module** (KernelSU → Modules → S23 Ultra Tweaks → Uninstall) and reboot. During that
boot the module cleans up after itself once the phone is unlocked:

- removes AirDrop's Play services flag overrides (and `wearretry`'s and `aanewui`'s), and puts back the Play services config copies the apply moved aside;
- uninstalls Samsung Language Core and its Call screening settings, if `callscreen` installed it;
- uninstalls the AI Core stub, if `weather` installed it (unpicking `weather` also removes it);
- puts the Camera app's Director's view setting back the way it was (`camextras`);
- puts the modem's original 5G+5G list back, if `dual5g` changed it (unpicking `dual5g` also does);
- drops Android's cached manifests of the apps the tweaks swap, so the stock apps are re-read;
- removes the files Charging watts and the Wi-Fi 7 icon keep in SystemUI's storage;
- stops the module's helper daemons (AirDrop's Mosey daemon and watcher, `aa60`'s and `aaextras`' Android Auto helpers, the log recorder);
- deletes `/data/adb/s23tweaks` (downloads, logs, backups) and the boot script.

The mounts themselves were already undone by the reboot. To clean up by hand:

```sh
adb shell su -c "sh /data/adb/modules/s23_ultra_tweaks/tweaks.sh cleanup"
```

Without removing anything, a plain reboot puts the phone back to stock except for those persistent
items (the flags do nothing on their own; `tweaks.sh unflag` removes just them).

<a id="known-limitations"></a>

## ⚠️ Known limitations

- **AirDrop needs One UI 9 build GZIF** (S918WVLU8GZIF, S918BXXUAGZIF, S918U1UEU8GZIF, S918USQU8GZIF, S918NKSU8GZIF or S9180ZHU8GZIF), or S918BXXSAGZK4 or S918U1UES8GZK4. The modules are built on the S918W kernel. The other five GZIF builds have the same Wi-Fi drivers and the same kernel symbol CRCs, checked with `tools/kocompat.py` and `tools/modcmp.py` against their firmware files, but only the S918W, S918B and S918U1 (GZK4) have been tested on a phone. S918BXXSAGZK4 runs the same kernel build, with 0 symbol CRC mismatches (`tools/kocompat.py` on two phones' modules), and AirDrop was tested on an S918B on it; S918U1UES8GZK4 runs it too, with 0 symbol CRC mismatches and the same `amss20.bin`, and AirDrop was tested on an SM-S918U1 on it (received from an iPhone, with Wi-Fi staying on 5 GHz). A different build needs the modules rebuilt (below).
  - **Custom kernels** (untested, opt-in): on one of those builds with a non-Samsung 5.15 android13 kernel, `su -c touch /data/adb/s23tweaks/allow-any-kernel` lets AirDrop and Wi-Fi 7 try anyway. The kernel needs `CONFIG_MODVERSIONS` and must not force module signatures. It still refuses the modules if any kernel symbol they use has a different CRC, and the module then puts the stock Wi-Fi driver back. Delete the file to go back to the check. AirDrop also needs the kernel's stock Wi-Fi stack: a kernel that ships its own `cfg80211.ko` (its `vermagic` isn't `5.15.197-android13-8-34343818-ab…`) makes the S24 driver fail to register, so AirDrop and Wi-Fi 7 are shown as not available there; the 6 GHz hotspot still works (issue #21).
- **Horizontal lock levels only up to about 20°** and isn't the S26's 360° lock (see [Horizontal lock](#horizontal-lock)).
- The Wi-Fi link to the PCIe bus stays at Gen2, so very large transfers may be slower than on an S24.
- `callrec` and `india` work on the carrier config of whatever sales code the phone runs (the folder in `mdc.system.path`). `callrec` decodes the stock `cscfeature.xml` on the phone (`files/omcdec`, from `src/omcdec`) and adds the two recording keys to every `FeatureSet`, so it needs no per-firmware files. `india` binds the INS files of S918BXXUAGZIF (One UI 9) over the phone's `cscfeature.xml`, `customer_carrier_feature.json` and `customer.xml`, and adds the INS keystrings and regulatory images to a copy of its prism folder. `india` also runs `resetprop` so the phone reports itself as the Indian S23 Ultra (model `SM-S918B`, sales code `INS`, country `IN`): Samsung's server then accepts it as an Indian device, so Samsung Wallet's India features (UPI, DigiLocker, transit) and the 6 GHz hotspot work. That is a runtime property override only — it reverts on reboot and writes none of the CSC files, so there is no factory-reset risk — but while it is on the reported model changes for every app, and adding bank payment cards may still fail because that path checks the real model through hardware attestation. So far `callrec` is tested on XAC and EUX, and `india` on XAC (carrier config and Samsung Wallet verified). Neither tweak ever writes the sales code (`mps_code.dat`, `sales_code.dat`, `omc.info`); changing those on disk can factory-reset the phone.
- **Many applies, or KernelSU soft reboots, close together can make the phone reboot**, and a reboot takes DFRoot's temporary root with it. Each apply that restarts Android and each soft reboot counts as a boot for Android's Rescue Party. Several in a few minutes look like a boot loop to it, so it reboots the phone: `adb shell getprop sys.boot.reason` then says `rescueparty_warm_reboot`. It keeps that state across the reboot, so a single restart soon afterwards can be enough to trip it again, with no modules installed at all. Space the applies out, or switch Rescue Party off while you experiment: `adb shell su -c 'setprop persist.sys.disable_rescue true'`, and clear the level it reached with `adb shell su -c 'setprop persist.sys.rescue_level 0'`. That setting stays across reboots, and while it's on a real boot loop (from any module or update) no longer gets the automatic recovery, so set it back to `false` when you're done testing. On S918U1UEU8GZIF and S918WVLU8GZIF, Rescue Party is not allowed to factory reset (`ro.config.crashrecovery.disable_factory_reset=true`), so all it does is reboot. Seen on an SM-S918U1; details in AGENTS.md.
- Tested on an SM-S918W (S918WVLU8GZIF, XAC, Android 17, Play services 26.45). On an SM-S918B (S918BXXUAGZIF, EUX) `airdrop`, `wifi7` (without a multi-link connection), `colortone`, `callrec` and `battery` have also been tested. A contributor tested the 24 fps unlock (now part of `profps`) on an S918B (S918BXXUAGZIF). On an SM-S918U1 (S918U1UEU8GZIF, XAA) `logvideo` records Log in HEVC, `tenbit` found its three changes in that build's own camera driver, and `colortone`, `highlights` (each alone and both together) and `profps`' 24 fps and 10× have been tested; its Charging watts recipe isn't built or tested yet. Reports from other models are welcome.

### Explored and dropped

These were tried on an S23 Ultra and left out. Each one fails for a reason a module can't change. The evidence (class names, log lines) is in AGENTS.md → Known dead ends.

- **24 MP in Photo mode** (S26 Camera Assistant): the Camera app has the code, but the S23's camera HAL offers no 24 MP stream or sensor mode.
- **Dual recording in Video, 120 fps on the 3×/10× in Pro video, and APV recording** (S25/S26 camera switches): each appears once switched on, but picking a Dual recording layout makes the camera service abort, 120 fps on the zoom lenses ends in frame request errors (*Unknown error occurred*), and turning APV on crashes the Camera app's settings screen.
- **Samsung Memory** (One UI 9.5): it closes at start below One UI 9.5, and its AI needs a Samsung service (`SpacClientService`) the S23 doesn't have.
- **Keyboard Now Nudge, natural-language Settings search answers and My Files summaries**: they need on-device models built for newer chips (none exist for the S23's SM8550), framework services the S23 doesn't start, or Samsung server credentials.
- **Notification summaries** (part of `highlights`): prioritising works; summaries need the same missing on-device model.
- **Wi-Fi 7 hotspot**: the S23's hostapd has no 802.11be code.

<a id="other-firmware-let-your-ai-agent-build-it"></a>

## 🤖 Other firmware: let your AI agent build it

The kernel modules only load on the exact kernel they were built for. If your S23 Ultra runs different firmware, the module page marks `airdrop` and `wifi7` as unavailable. You can build your own modules by handing the job to an AI coding agent (Claude Code, Codex, Cursor and similar):

1. Clone this repo and open the agent in it, on a computer with Docker and your phone connected over USB (rooted, USB debugging on).
2. Tell it something like:

   > Read AGENTS.md and build the kernel modules and payload for my phone's firmware. Show me every script before you run it on the phone.

[AGENTS.md](../AGENTS.md) tells the agent:

- **Rules for working on your phone:** show every script before running it, never write to a partition, and never touch the sales code.
- **What to download:** the Samsung kernel source for your firmware, the matching compiler, and the S24 firmware the payload files come from.
- **How to rebuild:** regenerate the symbol-version data from your phone's own modules, re-derive the values that change per firmware, and rebuild the payload.
- **How to test** safely on the phone, step by step.

It takes a few hours of mostly downloading and compiling. The Samsung source and the S24 firmware together are about 25 GB. The rest of the tweaks (`battery`, `features`, `hotspot6g`) don't need any of this.

<a id="building-the-kernel-modules"></a>

## 🛠️ Building the kernel modules

You only need this to change the modules or to support other firmware. To port everything to another firmware, see [AGENTS.md](../AGENTS.md). You need Docker (an x86-64 image; it runs under emulation on Apple Silicon), AOSP clang `clang-r450784e`, and Samsung's kernel sources from <https://opensource.samsung.com>:

- `SM-S918B_17_Opensource.zip` (S23 Ultra): extract `Kernel.tar.gz` to `/work/s23` in a Docker volume.
- `SM-S928B_17_Opensource.zip` (S24 Ultra): extract `Kernel.tar.gz` to `/work/s24`. The driver, Wondertap and `wonder` sources are under `vendor/qcom/opensource/wlan`.

```sh
docker build -t s23kbuild build -f build/Dockerfile
docker build -t s23kbuild16 build -f build/Dockerfile.cc16
run() { docker run --rm --platform linux/amd64 -v s23kvol:/work -v /path/to/clang-r450784e:/clang:ro \
          -v "$PWD":/repo:ro -v "$PWD/out":/out "$@"; }
run s23kbuild   bash /repo/build/prep-vendor-tree.sh   # Samsung's vendor-module config for GZIF
run s23kbuild   bash /repo/build/build-kiwi.sh         # out/kiwi_v2.ko
run s23kbuild   bash /repo/build/build-wonder.sh       # out/wonder.ko
run s23kbuild16 bash /repo/build/build-mhifix.sh       # out/mhifix.ko
run s23kbuild16 bash /repo/build/build-bwfix.sh        # out/bwfix.ko
```

`build/Module.symvers.base` and `build/extra.symvers` hold the export CRCs of the GZIF kernel and its vendor modules, so the modules load without `modprobe --force`. The phone-side helpers (`moseyrun`, `pbflag`, plus a static `sqlite3`) build with the Android NDK: `aarch64-linux-android34-clang -O2 -static`.

<a id="legal"></a>

## ⚖️ Legal

The scripts and the source in `src/` are GPL-2.0 (see `LICENSE`); the kernel modules have to be. The driver and `wonder` binaries are built from Samsung's and Google's GPL sources listed above. The release payload also contains files from the Galaxy S24 Ultra firmware (Qualcomm Wi-Fi firmware, Google's Mosey app and daemon). Those belong to their owners and are only provided so the S23 can use a feature its hardware supports. This project is not affiliated with Samsung, Google, Qualcomm or Apple. AirDrop is a trademark of Apple Inc.
