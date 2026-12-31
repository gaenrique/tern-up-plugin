# tern-up for Tern

A plugin for the [Tern](https://github.com/stencil-hq/tern) terminal. **Share** hands a look (picture, theme, settings, background) to [tern-up.dev](https://tern-up.dev) as a private draft; **Install** applies a theme from there; **Undo** takes it back. Unofficial, MIT. Plain Luau, no dependencies, nothing to build. [README.md](README.md) says what it does for people and what it reads, writes and sends: it is a promise, so change it together with the code.

**Words**: people read "theme" for the whole look and "colors file" for the CSS or JSON in it. Code, the API and this file say `setup` for the look and `theme` for that file, also in stored records: don't rename those.

Two halves, which Tern runs apart from each other:
- **Window half**, `window.luau` with `lib/`: everything people see. It runs on the thread that draws the window.
- **Host half**, `host.luau`: one pane that waits for a dropped file. Tern gives dropped files to panes, not to panels.

Panels are drawn by a third script, `ui/panel.luau`. It gets a model and reports presses, and has no access to files, programs or the network. Keep decisions out of it.

## Map

| File | What |
|---|---|
| `plugin.toml` | Id, version, entries |
| `window.luau` | Commands, button, widget, the link handler and its limits against flooding (`may_open`) |
| `host.luau` | The pane for a dropped picture |
| `lib/share.luau` | Share: take the picture, collect, show, send |
| `lib/install.luau` | Install and undo as the person sees them: ask, preview, apply, keep or go back |
| `lib/installs.luau` | Install and undo on disk: plan, records, copies, apply, roll back |
| `lib/look.luau` | Tern's settings: what would change, setting all in one step, waiting until Tern lists a theme |
| `lib/files.luau` | `swap`: change several files or none. `restore`: put back what can be put back |
| `lib/plugins.luau` | The person's other plugins: which are on, from where, which can change Tern's look, whose a widget is |
| `lib/site.luau` | Everything to and from the site: links, pages, `check_setup`, drafts |
| `lib/theme.luau` | Checks theme text, light or dark, `reaches_us` |
| `lib/panel.luau` | The one panel: dialog, corner card, buttons that wait (`settles`) |
| `lib/programs.luau` | The only place that starts a program |
| `lib/calm.luau` | Splits long work into short stretches |
| `lib/places.luau`, `picture.luau`, `words.luau` | Folders on each system; type and size of a picture by its contents; untrusted values as short plain text |
| `generated/` | The site's rules and about 1,500 cases. Never edit, see below |
| `ui/panel.luau`, `ui/panel.css` | How panels look |
| `tests/` | `run.py` (all tests), `rig.py` (a Tern of its own), `fake_site.py` (pretend tern-up), `unit/` (checks without a window), `commands.txt` (a scenario for `tern plugin test`), `system_links.py` (real links, GitHub's machines only) |

## What happens

**Share**: `share.start` → `take` runs Tern's `screenshot` command and finds the new file → `collect` reads settings, theme, background, plugins → `use` checks the picture → `review` shows all of it → Continue → once, if there are plugins that can change Tern's look, `ask_about_shapes` → `send` → `share.parts` → `site.draft` → `finished` opens the browser with `programs.open`. The person posts there.

**Install**: `install.ask` (typed or pasted) or `tern.route.link` with `may_open` and `site.id_of_link` → `install.start` → `site.setup`, which runs `site.check_setup` → `preview`, from `installs.plan` → Apply → `site.background` → planned again → `installs.apply` → with a theme `ask_to_keep`, else done.

**Inside `installs.apply`**: copy the files that will be replaced → store the record → write the files → wait until Tern lists the theme → set all settings in one step. Where Tern already has a theme of that name, a copy under a trial name proves first that Tern can read the new one.

**Undo**: `install.undo_last` shows `installs.plan_undo` → `installs.undo`: the person's files come back, then the settings, then our files go. One install at a time, the last first.

## Never change these by accident

1. **Nothing is sent before Continue and nothing applied before Apply.** Cancel sends nothing. A link or a web page can only open a preview.
2. **Private settings are taken out on the computer, before sending** (`rules.sort_settings`, an allowlist). The panel names them and never shows their values. Never send a setting because the site would filter it.
3. **The site is not trusted.** `check_setup` checks id, version, names, formats, settings, addresses and SHA-256 again. A setting or value that `rules.sort_settings` doesn't know is left out and named in the preview; what is broken or dangerous refuses the whole setup. Text from the site goes through `words.plain` and is marked as the site's.
4. **A theme must not load anything or touch our panels.** `theme.problem` also stops a `url()` put together through `var()`. `reaches_us` refuses CSS that names `tu-` or `tern-up`: so **every class in `ui/` starts with `tu-`**.
5. **All or nothing.** The record is stored before the first change, so a crash can be undone. After that, every failure in `installs.apply` ends in `fail`, which puts files back. If that fails too, the person learns which file and where the copy is.
   Tern saves settings in the background and can lose them when it ends (on macOS with the Dock's Quit). So `look.await_saved` comes before anything that undo needs goes away, and if they can't be saved, it stays.
6. **Undo never overwrites what the person changed since.** Settings are compared with what the install set, files by SHA-256; the rest is listed.
7. **A theme goes back after 30 seconds unless someone chooses Keep it** (`TO_DECIDE`), because a theme can make Tern unusable. The time is in the stored record and does not depend on the panel being visible; `look_after` asks again when a window opens or the plugin is loaded again, and every 10 seconds each window looks for one whose time is over (`look_around`), because the window that asked may be closed. A time more than a minute away means that the clock was set back: then it is over 35 s after a window first saw it. `taken` in the record lets only one window undo. Several windows can ask at once: so every undo names its install by number, and `installs.undo` checks that it is still the last one. The card leaves the keys to the terminal, so that typing can't keep a theme.
8. **Apply and Keep it wait until nobody has clicked for a second** (`settles`), and a new panel gives the keys to no button. Quick clicks meant for something else must not hit them.
9. **Programs get fixed arguments, never a shell.** `programs.open` takes only addresses that pass `site.is_own_page`. The draft's address is a secret: never log or store it.
10. **A setup's plugins are listed with their warning, never installed.** Of the person's own, only those switched on are sent. On from the start is only what the look needs (`kind` "needed": its widgets or theme come from it); what can change Tern's look ("shapes") is asked about; the rest is folded away. No name of one that is off leaves the computer: so `outgoing` leaves out its widgets too, and `keep_theme_names` the name of a theme for the other side. One exception: the shared theme goes with its own name, which the panel shows, also when the plugin it comes from is off. Checking the plugins has its own time limits: one that takes longer is asked about. Install leaves out widgets of plugins that aren't on, because Tern would show nothing in their place.
11. **Records on people's computers stay readable.** Installs are undone days later and after updates: the `installs` list in `tern.kv` and the copies in `installs/<number>/` must work with every later version. `~/.tern-up/installs` belongs to the site's own script; keep out.
12. **Nothing pops up or runs unasked**, apart from one welcome message ever and the way back of point 7.

## Limits of Tern that cost time

- **50 ms per call in the window half**, then Tern stops the code. Whatever grows with a theme runs in `calm.run` and calls `calm.rest()` in its loops: after 10 ms that yields and a timer goes on. After a rest any `cx` from before is stale: use the one `done` gets. `calm.rest` does nothing outside `calm.run`. After 10 s in all, `failed` is called.
- Avoid patterns that go back and forth over long blanks, like `^%s*(.-)%s*$`, on text from strangers. The test `large` has such themes.
- **`tern.fetch` follows redirects and can neither refuse nor show them.** So nothing private goes in a GET, and everything that comes back is checked. Limit the size with `stream`, as `ask` does.
- **CSS**: Tern has no `aspect-ratio`; pictures keep their shape through padding. What it doesn't know is dropped. Tern's repository lists what it supports in `docs/src/styles/css.md`.
- **Pictures** in a panel: at most 4096 a side and 16.7 million pixels.
- **Screenshots are named by the second**: two within one second replace each other, so `take` waits 2 s between them. The palette is still fading when a command runs, so it waits 600 ms too.
- **The palette searches titles only.** The command titled "tern-up: …" is there so that the plugin's name finds something. The titles that other texts quote are in `lib/words.luau`. The site prints those of Share, Install and Undo: change them together.
- **Themes are listed by name only**, and of two files with one name Tern reads the `.css`. Both are handled in `installs.plan` and `installs.apply`.
- **`program_icons`**: a plugin can't add entries, only change those there are.
- Tern reloads a plugin when any file in its folder changes. Write to `tern.plugin.data`, never beside the code.

## Tests

Needs Tern and Python 3.12, nothing else.

```sh
python tests/run.py                     # everything, 10 to 20 minutes
python tests/run.py unit                # checks without a window, about a minute
python tests/run.py share links         # by function name; the list is ALL in tests/run.py
TERN_UP_PICTURES=../pictures python tests/run.py looks     # also saves pictures of the panels
```

- Each test starts the installed Tern (`TERN_EXE` names another) in a new temporary home, with its own settings, daemon socket and an unreachable sign-in address. Never point a test at a real config, and never drive a Tern you didn't start.
- On Windows the windows and the clipboard are on a private desktop. **On macOS and Linux tests use your desktop and clipboard**, so they refuse to start unless `CI=1`.
- `fake_site.Site` takes setups and records drafts. `TERN_UP_TEST_SITE` counts only when set before Tern starts and only for this computer; every panel then says so. In that mode programs are replaced by `tests/stand_in.py`: no browser opens.
- A failed test prints the end of Tern's log, mostly also the panel's text, and with `TERN_UP_PICTURES` saves `failed-….png`.
- `tests/system_links.py` registers Tern for links and stops every Tern, so it only runs on GitHub's machines.

On GitHub, `test.yml` runs on Windows, macOS and Linux for `main` and pull requests. One system, and only some tests:

```sh
gh workflow run test.yml --ref BRANCH -f system=ubuntu -f tests="unit links"
gh run view RUN_ID --log-failed
gh run download RUN_ID -n pictures-ubuntu-latest     # only after a failure, kept 3 days
```

`system=macos-intel` runs on an Intel Mac, for when GitHub has no other free.

Look at `failed-….png` first: it is the window when the test failed. Then the panel's text in the log. These machines have no graphics card and are slow, so a timeout on one system may be only that. Never weaken a check to get green.

## Changing something

1. Find the promise it touches, in the list above and in the README.
2. Write the test first: a check in `tests/unit/unit.luau` if no window is needed, else a function in `tests/run.py`, added to `ALL`. For anything an attacker controls, add the hostile case to `errors`, `links`, `large` or the unit checks.
3. Run `unit` and the tests of that part, then everything. Look at the pictures when a panel changed: `looks` covers narrow, small, light and dark.
4. Changed text in a panel is probably expected by a test: search `tests/` for it.
5. **`generated/`** comes from the site's repository (`npm run plugin:rules` there, next to a checkout of this one). Without access to it, open an issue. `unit` runs its cases against `rules.luau`.
6. People don't get updates by themselves, and older copies leave out settings they don't know. So new rules go out here **before** the site accepts what they allow, and then the site raises `latest_plugin`.

## The site's side

Version 1 (`rules.api_version`); anything newer is answered with "update the plugin". No login, cookies or `Origin` header.

| Address | Use |
|---|---|
| `GET /api/s/<id>?v=1` | A public setup: id, revision, title, author, theme, settings, background, plugins. 404 when it isn't public |
| `GET /img/<32 hex>-thumb.webp` | Optional screenshot and wallpaper previews. The wallpaper key must match the full background. Never fetch the full picture for a preview |
| `GET /img/<32 hex>.webp` | Its background, only on Apply with the background selected |
| `POST /api/drafts?v=1` | Multipart: `image`, `themeName`, `themeCss` (CSS or JSON), `settingsJson`, `background`, `plugins`, `os`, `ternVersion`. 201 with `url` and `left_out`; errors have `error` and sometimes `fields` |
| `/share#<64 hex>` | Where the person finishes the draft. Whoever opens it first gets it; gone after 30 minutes |
| `/plugin?installed=1&links=1` | Tells the browser that links work, only on Linux and only when asked |
| `tern://tern-up/install?v=1&id=<id>` | The link, in exactly this form. `<id>` is 10 of `a-z0-9` |

Setups and drafts can have `latest_plugin`, a version like `1.0.0`. If it is newer than `version` in `plugin.toml` (`site.is_newer`), the preview and the end of Share show `words.UPDATE`. The command in it is a constant: never show one from the site.

New members in answers are ignored. Never require one without a new version.

## Releases

`tern plugin install github.com/gaenrique/tern-up-plugin` takes the newest commit of the default branch, and there is no other channel. **So `main` must always be good to install.**

1. Work on a branch. Merge only after `test.yml` passed on all three systems.
2. Raise `version` in `plugin.toml`; Tern shows it and never compares it, but the plugin compares it with the site's `latest_plugin`. Have the site raise that after the push, never before.
3. Update the README when it reads, writes, sends or runs anything new.
4. After the push, install it as people do, share once and install once.

People update by installing again with `--force`. Something bad on `main`: revert it at once and push; whoever installed it keeps it until they install again.

No personal data, private notes or paths of your own computer in code, tests, pictures or commits: this repository is public.
