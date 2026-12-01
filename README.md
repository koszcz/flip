# Flip

Flip is a light window switcher for macOS. It replaces Command+Tab and lists windows, not apps, so you can go straight to the window you want.

![The Flip switcher: a search field above a numbered list of windows, each with its app icon and app name](docs/screenshot.png)

- **Windows, front to back.** Every window has its own row. Minimized and hidden windows come last.
- **Pinned apps.** Pin the apps you use most. They stay at the top, so each one keeps its number.
- **Type to filter.** A few letters of the window title or app name narrow the list.
- **Small.** About 1,000 lines of Swift in one menu bar app. It has no settings and no dependencies.
- **Herdr status.** A [Herdr](https://herdr.dev) window shows whether its coding agents are blocked, done or working.

## Keys

Hold Command and press Tab to open the switcher. Keep Command down while you use these keys:

| Key | What it does |
| --- | --- |
| Tab, Down or Right | Moves to the next window |
| Shift+Tab, Up or Left | Moves to the previous window |
| Release Command | Switches to the selected window |
| 1 to 9 | Switches to the window with that number |
| P | Pins the selected app, or unpins it. See [Pin apps](#pin-apps) |
| Q, then Q again | Quits the selected window's app and keeps the switcher open. The first Q asks you to confirm. Press Q again within 2 seconds to quit |
| Escape | Closes the switcher without switching |

You can also click a row to switch to it.

### Filter the list

Type a letter while the switcher is open. The switcher then stays open after you release Command.

| Key | What it does |
| --- | --- |
| Letters | Filter by window title, app name and status. Each word must match letters in order, so `dev doc` finds "Apple Developer Documentation" |
| Delete | Removes the last letter |
| Return | Switches to the selected window |
| Escape | Closes the switcher without switching |

## Pin apps

Pin an app to give it a fixed place at the top of the list. The first app you pin is always Command+1, the second is always Command+2, and so on.

1. Open the switcher and select a window of the app.
2. Keep Command down and press P.

The app moves to the top, above a line that sets the pinned apps apart. Press Command+P on it again to unpin it.

- **Each pinned row shows the app's front window.** The app's other windows stay in the list below the line.
- **A pinned app without a window keeps its row.** The row says "not running" or "no windows". Choose it to open the app.
- **Herdr windows are pinned by instance.** Pin "emr" and "dot" separately. Flip opens a closed instance with `~/.local/bin/herdr-instance <name>`.
- **Typing a filter sorts by match.** The numbers then follow the filtered list, not the pins.

Flip keeps the pins in its user defaults. To remove them all, quit Flip and run `defaults delete local.dotfiles.flip pinned`.

## Install

You need macOS 14 or later and the Xcode Command Line Tools. Run `xcode-select --install` if you do not have them.

1. Clone this repository and open its folder:

   ```sh
   git clone git@github.com:koszcz/flip.git
   cd flip
   ```

2. Create a local signing certificate. You do this once per Mac, and macOS asks for your password:

   ```sh
   ./make-cert.sh
   ```

3. Build Flip and start it:

   ```sh
   ./build.sh --open
   ```

4. Allow Accessibility access when macOS asks. Flip starts to work as soon as you allow it.

5. To start Flip when you log in, click its menu bar icon and choose **Open at Login**.

The build installs Flip as `~/Applications/Flip.app`. Set `FLIP_APP` to install it somewhere else.

Quit AltTab or any other window switcher first, so the two do not both react to the same keys.

### Why the certificate

macOS ties the Accessibility permission to the app's signature. `make-cert.sh` creates a self-signed certificate named "Flip Local Signing" in your login keychain, and `build.sh` signs Flip with it. The signature then stays the same across builds, and macOS keeps the permission.

Without the certificate, the build still works, but you must allow Accessibility access again after each build. To sign with another identity, set `FLIP_SIGN_IDENTITY`.

## Update

Pull the changes and build again. The build stops the running Flip and replaces it:

```sh
git pull
./build.sh --open
```

## Herdr windows

Flip gives [Herdr](https://herdr.dev) windows a more useful row. You do not need Herdr to use Flip.

- **Name.** The row shows "Herdr" as its main label, with the name of the Herdr instance beside it instead of the window title. If an alias in `~/.zshrc` opens the instance, such as `alias dot="herdr-instance dotfiles"`, the row shows the alias.
- **Status.** A badge shows the most pressing status of the instance's agents: blocked, then done, then working. Flip reads the agents from `~/.local/bin/hc ls --json`. When the instance has a `folders.json`, Flip counts only the agents in those folders.
- **Icon.** To give an instance its own icon, save an SVG file as `~/.config/flip/icons/<name>.svg`, where `<name>` is the name the row shows. Restart Flip after you add or change an icon. Without the file, the row shows Herdr's icon.

## What you should know

- **Flip turns off the macOS app switcher while it runs.** It turns the macOS switcher back on when you quit Flip. If Flip crashes, Command+Tab does nothing until you start Flip again or log out.
- **Flip uses private macOS calls.** They bring one window to the front, as AltTab does, and turn the macOS switcher off. A macOS update can remove them. Flip then uses public calls to bring the app forward and raise the window, and the macOS switcher may stay on.
- **Flip watches the keyboard.** It needs Accessibility access to see Command+Tab and to read window titles. It stores nothing and sends nothing.

## Remove Flip

1. Click the menu bar icon and choose **Quit Flip**. Command+Tab opens the macOS switcher again.
2. Delete `~/Applications/Flip.app`.
3. Remove Flip under **System Settings > Privacy & Security > Accessibility**.
4. To remove the certificate, open Keychain Access and delete "Flip Local Signing" from the login keychain.

## Work on Flip

| Path | What it holds |
| --- | --- |
| `Sources/HotKeys.swift` | The event tap that reads the keys |
| `Sources/Switcher.swift` | What the switcher shows and what each key does |
| `Sources/Panel.swift` | The floating panel and the list it draws |
| `Sources/Pins.swift` | The pinned apps, and how Flip opens one that has no window |
| `Sources/Windows.swift` | The window list, and the calls that bring a window to the front |
| `Sources/Herdr.swift` | Herdr instances, agents and icons |
| `Sources/Fuzzy.swift` | How Flip scores a typed filter against a row |
| `build.sh`, `make-cert.sh` | The build and the signing certificate |
| `tools/make-screenshot.sh` | Draws `docs/screenshot.png` |

The screenshot is drawn by Flip's own list view with sample windows, not captured from a screen. Run `tools/make-screenshot.sh` after you change how the list looks.

## License

Flip is free to use, change and share under the [MIT License](LICENSE).
