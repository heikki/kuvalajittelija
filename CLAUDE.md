# CLAUDE.md

- Build with `./build.sh`. `./build.sh --install` builds the last commit and replaces ~/Applications/Kuvalajittelija.app.
- Write comments and commit messages in ASD-STE100 style: one idea per sentence, active voice, imperative commit subject.
- No real person names in committed files. The project data in ~/Library/Application Support/Kuvalajittelija stays out of git.
- Check the page without a window: `KL_SNAP=<png> KL_JS=<code> build/Kuvalajittelija.app/Contents/MacOS/Kuvalajittelija` writes a picture of the page, prints the result of the code and quits. `KL_WAIT=<seconds>` sets the wait before the code (default 4).
- `KL_WAIT=<seconds>` sets the wait before `KL_JS` (default 4). `KL_JS2=<code>` runs 1.5 s after `KL_JS`, when its animations are done.
- Test the model with `swift test`. The model in `Sources/Core` has no AppKit or Photos code.
- `KL_SNAP=<png> KL_CHECK=1 build/Kuvalajittelija.app/Contents/MacOS/Kuvalajittelija` compares the export plan of the page with the plan of the Swift model and writes the differences.
- `KL_NATIVE=1` starts with the native SwiftUI view (`Sources/Native`). With `KL_SNAP`, the picture shows the native view.
