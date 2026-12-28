# CLAUDE.md

- Build with `./build.sh`. `./build.sh --install` builds the last commit and replaces ~/Applications/Kuvalajittelija.app.
- Write comments and commit messages in ASD-STE100 style: one idea per sentence, active voice, imperative commit subject.
- No real person names in committed files. The project data in ~/Library/Application Support/Kuvalajittelija stays out of git.
- Test the model with `swift test`. The model in `Sources/Core` has no AppKit or Photos code.
- Check the view without a window: `KL_SNAP=<png> build/Kuvalajittelija.app/Contents/MacOS/Kuvalajittelija` writes a picture of the window and quits. `KL_WAIT=<seconds>` sets the wait before the picture (default 6). The picture shows no photos when the shell has no access to the Photos library.
- Measure the smoothness of the time line with `KL_PERF=1`. The app writes the frame times to the standard error and quits. `KL_PERF=pinch` measures only the pinch.
- The app is a SwiftUI app (`Sources/App.swift`, `Sources/Native`). AppKit stays only in small adapters, for example the drag steps in `TimelineAnchor.swift` and the dialogs of the import and the export. The files of the project keep the form of the earlier web page, so old projects stay readable.
- `KL_PROJECT=<folder>` uses another project folder. Test with a copy of the project, not with the real project.
- `KL_SHEET=import` with `KL_SNAP` opens the import sheet with sample albums. The picture then shows the sheet. Its background is clear, so lay it on a dark colour to read it.
- A test copy has the title "Kuvalajittelija (testi)" and an orange TESTI ribbon on its icon. `TestMark.swift` marks each app outside the Applications folders and each run with a `KL_` variable.
