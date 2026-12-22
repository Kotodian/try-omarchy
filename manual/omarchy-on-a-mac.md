# Omarchy on a Mac

Omarchy runs as it does on any computer. Try Omarchy connects it to your Mac in the following ways.

## Keyboard and language

- **Command is Super** whenever the Omarchy window is focused. For shortcuts that macOS would take first, grant Accessibility (**Device Control and Data Access** on macOS 27.0–27.2; **System & App Protection Override** on macOS 27.3 and newer; see [Getting started](getting-started.md#permissions)).
- **The Mac's dedicated keys stay with macOS** by default: brightness, Mission Control, Spotlight, Dictation and Do Not Disturb. Choose **Startup → Keyboard → Configure…** in the launcher to send any of them to Omarchy instead. The same sheet can send the media keys (previous, play/pause, next) to Omarchy while its window is focused. Volume always stays with macOS.
- **Back to the Mac:** press **Control–Option–G** to give the keyboard back to macOS, so Command–Tab and other Mac shortcuts work again, even in full screen. Click in Omarchy or switch back to it to return. Change the shortcut in the same sheet, under **Shortcuts**.
- **Switch Mac apps directly:** under **Shortcuts**, use **Record Shortcut…** to keep Command–Tab and Command–Shift–Tab with macOS while Omarchy has the keyboard.
- **Keep macOS shortcuts,** such as Control–arrow to switch Spaces. In the same sheet, under **Shortcuts**, pick one of macOS's Spaces shortcuts or record your own. Omarchy no longer receives a shortcut you keep.
- **Mac layouts work as printed.** That covers ANSI, ISO and JIS keyboards. On JIS, **かな** and **英数** turn the input method on and off. On a Mac with a Korean, Chinese or Japanese input source, Omarchy's input method follows the Mac's: switching with **Caps Lock** (한/영 on Korean Macs) or 🌐 switches Omarchy too. Hold Caps Lock for capitals. Control–Space stays with Omarchy. This needs the same permission.
- **The language comes from the Mac on first boot:** English, Chinese, Korean or Japanese. Other languages fall back to English. Later, change it inside Omarchy. Omarchy's own menus are in English only.

## Clipboard, audio and camera

- **Copy and paste work in both directions,** for text and images.
- **Audio:** Omarchy's sound controls list the Mac's speakers and microphones, plus **Mac System Default**, which follows whatever the Mac uses. Switching takes effect immediately.
- **Camera:** the Mac's camera appears in Omarchy as **Mac Camera**. Browsers and video call apps can use it like any webcam.

## Display, power and time

- **The notch:** in full screen on a MacBook with a notch, Omarchy uses the whole screen, and its bar sits beside the notch like the macOS menu bar. Turn off **Camera notch** in the launcher to keep Omarchy below the notch.
- **More displays:** turn on **All Displays** in the launcher, and in full screen Omarchy uses every display connected to the Mac, each as its own Hyprland monitor, arranged as in System Settings. Displays are counted when Omarchy starts, so plug one in or out, then restart Omarchy. The first-boot setup and the boot messages show on the Mac's main display, the one with the menu bar in System Settings; until the desktop starts, the other displays say "Display output is not active", QEMU's sign for an output the guest has not turned on yet. macOS's **Displays have separate Spaces** has to be on, which it is by default. If it's off, turning on **All Displays** offers to open **System Settings > Desktop & Dock**, where it's under Mission Control. Log out and back in after changing it. **View > Exit Full Screen** leaves full screen on every display at once. Each display can take its own scale in Omarchy's monitor panel, and the pointer still lands under the Mac's cursor.
- **Trackpad:** pinch to zoom works, and a two-finger swipe goes back or forward in browsers. After a flick, scrolling keeps gliding in apps that support it, as on a Linux laptop.
- **Mouse:** a mouse's Back and Forward side buttons go back and forward in browsers.
- **Pointer:** with VirGL graphics, the Mac draws the pointer, including after Omarchy locks or leaves the screensaver.
- **Battery:** the Mac's battery and charging state show in Omarchy's bar. Power profiles change nothing, because macOS manages power.
- **Stay Awake:** turning on Omarchy's Stay Awake keeps the Mac's display awake too, until you turn it off, log out or shut Omarchy down.
- **Time:** Omarchy follows the Mac's time zone unless you choose another one. Its clock catches up after the Mac sleeps.
- **Memory:** memory Omarchy isn't using goes back to macOS.

## Different from real hardware

- **No suspend.** Omarchy hides Suspend and Hibernate. When the Mac sleeps, the VM pauses with it.
- **Video decoding and encoding use the CPU** by default, so high-resolution playback can stutter. Turn on **Virtual Machine → Video Acceleration** (Beta) in the launcher to use macOS VideoToolbox for H.264 and HEVC decoding and encoding in apps that use VA-API on the next launch.
- **Vulkan is experimental.** Local builds with Venus can use the Apple GPU. Install `vulkan-virtio` and `vulkan-tools` in the guest. Check for `Virtio-GPU Venus (Apple …)` in `vulkaninfo --summary`, then run `vkcube --wsi wayland`. Older kernels and drivers may lack host page alignment support. Game compatibility varies.
- **KosmicKrisp uses ANGLE by default.** Vulkan apps can share supported linear images with the compositor through DMA-BUF. The main window can display the guest desktop directly from shared GPU memory. It skips presentation while fully covered. The bundled GAMUT wallpaper uses OpenGL ES. If you installed GAMUT manually, rebuild it with the [current wallpaper patch](../guest/package/README.md#video-wallpapers). Other apps requiring desktop OpenGL 3.3 may fail to draw.
- **Some apps draw without the GPU.** Ghostty and Kitty use software rendering. They work, just with less acceleration.
- **Nested virtualization is off.**

## Niri-glass

The complete Niri build starts Niri-glass and Noctalia automatically on a new VM or after an integration upgrade. It uses the standard Omarchy automatic login. If offline dependencies cannot be installed, the original desktop starts. Check `journalctl -b -u greetd` for details.

To switch back, run `sudo try-omarchy-desktop hyprland` and restart the VM. To select Niri again, run `sudo try-omarchy-desktop niri` and restart.

Command+Return opens Foot, Command+Space opens the Noctalia launcher, and Command+S shows the control center. Use Command+Left and Command+Right to move between columns. Command+O opens the overview.

Command+Shift+Space opens Omarchy Apps and Packages. Choose Apps to launch an application, or browse Install and Remove. Choose Package under either menu for the Arch package picker. You can also search for “Omarchy Install Package” or “Omarchy Remove Package” in Noctalia.

Windows use 80% opacity so the glass effect shows through. Command+Shift+G toggles this for the focused window. Foot uses its own background transparency. Full-screen windows keep their original opacity.

Without GAMUT, Noctalia manages the wallpaper in this session. Choose one in its settings or run `noctalia msg wallpaper-set "$HOME/Pictures/beach.png"` with your image path. This choice stays in the VM.

### GAMUT

The complete build initializes [GAMUT](../guest/package/README.md#optional-gamut-profile) with Waybar, a Material Shell dock and the wallpaper bundled at build time. It skips initialization when conflicting profile files exist. Later starts preserve your wallpaper. Noctalia still provides the launcher and control center. Press Command+Shift+Comma for GAMUT settings or Command+H for the Hub. Change the wallpaper in GAMUT settings.

With the optional [VideoToolbox bridge](../guest/package/README.md#video-wallpapers), GAMUT copies a selected MP4 through the Mac shared folder. On KosmicKrisp, the Mac decodes the clip during playback and shares GPU textures with GAMUT. GAMUT sends supported NV12 frames directly to Niri at the video frame rate. The video can take a few seconds to start. Unsupported clips fall back to GStreamer. Older builds may keep a decoded copy in `~/.cache/material-shell/video.nv12`. On Niri, playback pauses after 10 seconds of inactivity or while a window has focus outside the overview. This affects only GAMUT video wallpapers. Video playback pauses when the Mac window is completely covered and resumes when visible.

Key repeat starts after half a second. Adjust the keyboard repeat delay in GAMUT settings if you prefer a different pace.
