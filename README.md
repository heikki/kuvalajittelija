# <img src="Resources/icon.png" alt="" width="40" align="top">&ensp;Kuvalajittelija

A Mac app that groups scanned photos from the Photos library into albums by shooting session. It shows the groups on a time line, lets you fix them by drag and drop, and makes the albums in Photos in your order. The UI is in Finnish.

## Use

1. Choose Arkisto › Tuo albumit Kuvista and select the albums with the scans.
   The app reads the photos, finds the print size, the corner type and the colour, and groups the photos with Vision feature prints.
   At each start, the app reads the albums again. New photos come to the loose photos, removed photos go away, and changed captions come from the files.
2. Check the groups on the page. Näytä › Natiivinäkymä shows the new native view of the time line. In it, drag photos between albums, to the loose photos or to Uusi albumi, and change the names and the years of the open album. Muokkaa › Kumoa undoes a change. A click on a photo opens it large. The arrow keys show the other photos of the album, and Option and an arrow move the photo in the album. M moves the photo to another album. Näytä › Suurenna tekstiä (⌘+) and Pienennä tekstiä (⌘-) change the text size.
   Check the groups on the page. Drag photos between albums, give the albums names and dates, and put the photos in order.
   The page shows the photos straight from the Photos library. The app keeps no copies of them.
   The app keeps each change at once in `~/Library/Application Support/Kuvalajittelija/projekti/state.json`.
3. Choose Arkisto › Luo albumit Kuviin. The app makes the albums in the folder "Kuvalajittelija" of the Photos library, in one subfolder for each decade of the time line.
   The app puts the photos in the page order as the custom order of the album. A second export updates the albums that it made before.

## Install

```
git clone https://github.com/heikki/kuvalajittelija
cd kuvalajittelija
./build.sh --install
```

The app goes to `~/Applications/Kuvalajittelija.app`. Open it from there or with Spotlight.
At the first album export, macOS asks for the permission to use the Photos library.

## Build

Build with `./build.sh`. `./build.sh --install` builds the last commit and copies the app to `~/Applications`.
The app needs macOS 27 and the permission to read and change the Photos library.
`swift test` tests the model in `Sources/Core`: the albums, the years and the export plan.
`swift tools/make-icon.swift` draws the icon and writes `Resources/AppIcon.icns` and `Resources/icon.png`.
The grouping method comes from `tools/photo-groups.swift` in the [Skanneri](https://github.com/heikki/skanneri) repository. Skanneri makes the scans.
