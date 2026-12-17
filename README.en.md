# GifCat

[Tiếng Việt](README.md) · **English**

A macOS app that downloads videos, turns them into GIFs and video stickers, and pushes them to your Telegram sticker pack.

> GifCat is not an official X or Telegram product.

| Light | Dark |
| --- | --- |
| ![GifCat in light mode](docs/en-light.png) | ![GifCat in dark mode](docs/en-dark.png) |

## Features

- Paste an X post link or a `.mp4` link to download, or drop an mp4 into the window.
- Convert videos to GIF, shrinking them until they fit the size limit you set.
- Make Telegram video stickers (WEBM VP9, 512px long side, up to 3 seconds, 256KB).
- Manage sticker packs: create, rename and delete packs; remove, re-emoji and reorder stickers.
- Choose which part of the video and which frame to keep.
- Push stickers to your Telegram pack, with a swipe mode for quick review.
- Filter, search, find duplicate videos; deleted files go to the Trash.
- English and Vietnamese interface, following your system language.
- A few sample cat GIFs on first launch, which you can delete like any other.

## Requirements

- macOS 26 or later. **There is no Windows version.**
- ffmpeg: `brew install ffmpeg`

## Install

Download the zip from **Releases**, unzip it and drag the app into `Applications`.

The app is not notarized by Apple, so macOS blocks it the first time. Open **System Settings → Privacy & Security** and choose **Open Anyway**.

### Build it yourself

You need Xcode or Command Line Tools with the macOS 26 SDK (`xcode-select --install`).

```bash
./app/build.sh
```

This creates `GifCat.app` in the repository root.

## Set up the Telegram bot

1. Create a bot with [@BotFather](https://t.me/BotFather) and copy its token.
2. In the app, open **Telegram Settings** (`⌘,`) and paste the token.
3. Send `/start` to your bot, then press **Get ID**.

The token is stored in your Keychain, not in a file.

## Where your files are

By default in `~/Pictures/GifCat`: `mp4/` (source videos), `gif/`, `sticker/` (`.webm`) and `gitcat.db` (which stickers were pushed). If `gitcat.db` already exists next to the app or in `~/gitCat`, that folder is used instead.

## Command line

```bash
GIFCAT_DIR=~/Pictures/GifCat ./mp42gif.sh
```

```bash
GIFCAT_DIR=~/Pictures/GifCat ./sticker.sh gif/name.gif
```

## Please note

You are responsible for what you download and share. Respect the rights of the people who posted it and the terms of X and Telegram. Downloading from X may stop working when X changes.

## Testing

```bash
./tests/run.sh
```

GitHub Actions runs this and a test build on every push.

## Releasing

Push a tag such as `v1.0.1`. GitHub Actions builds the app and publishes it to Releases.

## License

[MIT](LICENSE) covers the source code. The sample GIFs in `app/samples/`, the icon and the cats shown in the screenshots belong to their original authors and are not covered by it.
