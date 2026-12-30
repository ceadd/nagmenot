<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="NagMeNot icon">
</p>

<h1 align="center">NagMeNot</h1>

<p align="center">
  <b>Stop the nag.</b><br>
  Drop an app you downloaded from GitHub on the window and it opens normally, without the "can't verify" warning. Free, open source, and made for the Mac.
</p>

<p align="center">
  <a href="https://github.com/ceadd/nagmenot/releases/latest"><b>⬇︎ Download for Mac</b></a>
  &nbsp;·&nbsp; Apple Silicon · macOS 14+
  &nbsp;·&nbsp; Made by CEADD (Chad L)
  &nbsp;·&nbsp; <a href="#-support-nagmenot">☕ Donate</a>
</p>

## ☕ Support NagMeNot

> **NagMeNot is free, with no ads, no tracking, and no subscription. It's built and maintained by one person in their spare time.**
>
> If it's saved you a trip to System Settings (or a Terminal command you had to look up again), consider sending a few bucks in Bitcoin. Every donation, however small, keeps updates coming.
>
> **Bitcoin:** `bc1qcz9j8l67glnq72xmxn82gctz2pc2wapq05cnyw`
>
> <details><summary>Show QR code</summary><br><img src="docs/images/bitcoin-qr.png" width="200" alt="Bitcoin QR code for bc1qcz9j8l67glnq72xmxn82gctz2pc2wapq05cnyw"></details>
>
> Not into crypto? A ⭐ on this repo helps more people find it, and that's free.

<p align="center">
  <img src="docs/images/main-working.png" width="560" alt="NagMeNot after clearing three apps">
</p>

## Why

Plenty of great Mac apps on GitHub are made by people who don't pay Apple $99 a year for a Developer ID. When you open one, macOS says it "can't verify" the app and sends you to **System Settings → Privacy & Security → Open Anyway**. Every time, for every app.

The quick fix is a Terminal command, `xattr -cr /Applications/SomeApp.app`, which removes the "downloaded from the internet" flag. NagMeNot removes that flag for you. Drag the app in and you're done.

## Features

- **Drag and drop:** drop one app or a whole stack on the window or the Dock icon, use **Open With → NagMeNot**, or click **Choose Apps…**
- **Does one thing:** it removes the "downloaded from the internet" flag (`com.apple.quarantine`) from the app you drop, nothing else. It doesn't change the app's files, re-sign it, or upload anything.
- **Handles protected apps:** if your account can't change an app, macOS asks for your password and NagMeNot tries again.
- **Open it right away:** every cleared app gets an **Open** button.
- **Automatic updates:** new versions install themselves and clear their own warning, so NagMeNot never nags you either.

> Only clear apps you trust. The warning is there because macOS can't check who made the app.

## Getting started

1. Download **NagMeNot.zip** from [Releases](https://github.com/ceadd/nagmenot/releases/latest), unzip it, and drag **NagMeNot** into your **Applications** folder.
2. Open it. Yes, the irony: NagMeNot isn't signed with a paid Apple developer certificate either, so the first time macOS will say it "can't verify" it. Get past it **once** with either option:

   **Option A: Terminal (quickest).** Paste this and press Return:
   ```bash
   xattr -cr /Applications/NagMeNot.app
   ```
   Then open NagMeNot normally.

   **Option B: System Settings (no Terminal).** Try to open NagMeNot and click **Done** on the warning. Go to **System Settings → Privacy & Security**, scroll down, click **Open Anyway** next to NagMeNot, and confirm.

3. From now on, drop any new app on NagMeNot's window. That's it.

### If macOS blocks a change

On newer versions of macOS, changing another app can need the **App Management** permission. If a row says *macOS blocked this*, click **Open Settings**, turn on NagMeNot under **Privacy & Security → App Management**, and drop the app again.

### Updates

NagMeNot checks GitHub for a new version once a day. When it finds one, it downloads in the background and a banner appears. Click **Restart Now**, or just keep working and it installs the next time you quit. The update runs `xattr -crs` on the new NagMeNot, so you won't see the warning again. To check by hand, use **NagMeNot → Check for Updates…**

<p align="center">
  <img src="docs/images/about.png" width="420" alt="About NagMeNot">
</p>

## License

NagMeNot is free software under the [MIT License](LICENSE).

## Building from source

You need Xcode (or the Command Line Tools) with Swift 6.

```bash
make        # builds build/NagMeNot.app and build/NagMeNot.zip
make test   # unit tests
make icon   # re-renders Resources/AppIcon.icns
```

To refresh the screenshots in this README: `scripts/screenshots.sh Demo1.app Demo2.app …`
