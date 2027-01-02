# <img src="Resources/icon.png" alt="" width="40" align="top">&ensp;Kuvalajittelija

A Mac app that helps you sort scanned paper photos into albums. It reads the scans from Photos, shows them on a time line, lets you make the albums, and makes the same albums in Photos. The app keeps no copies of the photos. It changes only their dates in Photos, and only when you ask. The UI is in Finnish.

## Setup

Requires macOS 27 or later and Xcode.

```sh
./build.sh             # build build/Kuvalajittelija.app
./build.sh --install   # build the last commit and copy it to ~/Applications
```

At the first start, macOS asks for permission to use the Photos library.

## Use

1. Choose **Arkisto → Tuo albumit Kuvista…** (⌘I) and select the albums with the scans. All photos come to the loose photos. The app makes no albums itself. To add more albums later, do this step again and keep the earlier albums selected. If you clear an earlier album, the app hides its photos.
2. Make the albums. Drag photos between albums or to the loose photos, and drag a photo to change its place in the album. To make a new album, right-click a photo and choose **Tee uusi albumi tästä kuvasta**. To change the name or the year of an album, right-click the album and choose **Nimeä uudelleen** or **Muuta vuotta**. The side bar at the left shows one decade or all years. The menu above the albums shows one topic, for example the funerals of all years, and the search (⌘F) finds albums by name or year. Drag a photo to a decade at the left to move it to the loose photos of that decade. Drag an album by its name or by an empty place to another album to join them. Click a photo to see it large. A stripe in the corner marks a photo with a caption. Hold the pointer on the photo to read it. To see a photo in Apple Photos, right-click it and choose **Avaa Kuvat-sovelluksessa**. **Muokkaa → Kumoa** (⌘Z) undoes a change. **Näytä → Irtokuvat** (⌃⌘S) hides or shows the side bar of the loose photos.
3. Choose **Arkisto → Luo albumit Kuviin…** (⌘E). The app makes the albums in the folder "Kuvalajittelija" in Photos, with one subfolder for each decade. A second export updates the same albums, also after you change the name of an album. It removes from Photos the albums that you removed or joined in the app. The photos stay in the library. The app asks first and names these albums. An album of the folder that the app did not make stays.
4. To give the photos their dates in Photos, choose **Arkisto → Kirjoita päivämäärät Kuviin…**. The app tells how many photos get a new date and asks once. Each photo gets its date on the time line, also when the year is an estimate of the app. Photos needs a full date, so a year becomes the first of January. The times of a day follow the order of the albums and of their photos. Thus the photos have the same order when you sort them by date in Photos. The number of the dates that are not in Photos yet shows below the decades. A click on it starts the same command. The app cannot undo this step. The original files do not change.

The app saves each change at once. At each start, it reads the albums from Photos again and adds the new photos to the loose photos. It also reads the dates again. When you change the date of a loose photo in Photos, the photo moves on the time line. A year that you gave in the app and did not write to Photos yet stays. A date that you gave to an album always comes from the app.

To scan the photos, use [Skanneri](https://github.com/heikki/skanneri).

## Claude

The app gives its albums and photos to Claude through MCP. Claude can show the photos of an album, name albums, join albums and move photos. One undo removes all changes of one request of Claude.

Tell Claude about the app once. In the Claude app, open Settings › Developer › Edit Config and add the server to `claude_desktop_config.json`:

```json
{"mcpServers": {"kuvalajittelija": {
  "command": "/Users/<you>/Applications/Kuvalajittelija.app/Contents/MacOS/Kuvalajittelija",
  "args": ["--mcp"]}}}
```

In Claude Code, run `claude mcp add --scope user kuvalajittelija -- ~/Applications/Kuvalajittelija.app/Contents/MacOS/Kuvalajittelija --mcp`.

The server talks to the app that runs. When the app does not run, the server opens it.
