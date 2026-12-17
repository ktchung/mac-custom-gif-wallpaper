# Custom Live Wallpaper

I'm on MacOS Tahoe 26.5.2, it's 2026 and Apple still wouldn't allow me to use
custom GIF as animated wallpaper.

I looked up for solutions, and all I found were third-party apps that ask me
to subscribe to pro, or wants a video file (e.g. `.mov`) instead of GIF.

So I just opened Codex and asked for an app instead. I don't know Swift so it's
100% vibed, except this introduction.

# README

A small personal macOS menu-bar app that displays a local animated GIF behind
the desktop icons.

The generated master app-icon artwork is stored at `Design/AppIcon-1024.png`.
The Xcode asset catalog contains the corresponding macOS icon sizes.
The menu-bar item uses a custom monochrome template derived from the same
staggered-frame and aurora motif, so macOS can tint it correctly.

## Features

- Choose a new local GIF whenever you want.
- Fill, fit, or stretch the image.
- Pause below 20% battery while the Mac is running on battery power.
- Pause when the frontmost app occupies a full display.
- Pause and resume safely across sleep and wake.
- Pause while the display is asleep or the secure Lock Screen hides the desktop.
- Optional launch at login.
- Supports all connected displays.
- Optimizes GIFs once into a cached, hardware-decodable movie for efficient playback.

If the wallpaper freezes or turns black, choose **Reset Wallpaper** from the
menu bar. This recreates playback on all displays and preserves your GIF,
scaling mode, and pause settings.

## Run it

1. Open `CustomLiveWallpaper.xcodeproj` in Xcode.
2. Choose the `CustomLiveWallpaper` scheme and **My Mac**.
3. Press **Run**.
4. Choose your GIF in the settings window.

The app runs as a menu-bar utility and intentionally has no Dock icon. Closing
the settings window does not quit the app or stop the wallpaper. Use the Custom
Live Wallpaper icon (three staggered frames) in the menu bar to choose another
GIF, reopen Settings, pause playback, or quit.

## Make Launch at Login reliable

Login-item registration works most reliably from a stable app location:

1. Build the app in Xcode.
2. In Xcode's Products group, Control-click `CustomLiveWallpaper.app` and
   choose **Show in Finder**.
3. Copy the app to `/Applications`.
4. Quit the Xcode-launched copy and open the copy in Applications.
5. Enable **Launch at login** in the app's settings.

The project is configured for local ad-hoc signing and does not require a paid
Apple Developer account.

## Lock Screen limitation

macOS does not expose a public API that lets a normal application draw a custom
animation through the secure Lock Screen. When a GIF is selected, the app also
asks macOS to use it as the normal system wallpaper. macOS displays that as a
still image wherever the live wallpaper window cannot appear, including the
Lock Screen.

This project intentionally avoids private wallpaper APIs and modifications to
macOS wallpaper caches.

## Resource use

When a GIF is selected for the first time, the app converts one animation loop
into a cached H.264 movie with a maximum dimension of 1920 pixels and a target
frame rate of 20 fps. AVFoundation then handles looping playback. Later launches
reuse the cached movie, so the original GIF remains the source without being
decoded again on every frame.

The app checks battery and full-screen state once every two seconds, with a
half-second timer tolerance. Resource use still depends on the wallpaper and
the number of connected displays, because each display has its own player.
