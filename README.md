# tern-up for Tern

Share how your [Tern](https://github.com/stencil-hq/tern) looks on [tern-up.dev](https://tern-up.dev), and install themes
from there. An unofficial plugin by the person who runs tern-up; not affiliated with Stencil, the makers of Tern.

```sh
tern plugin install github.com/gaenrique/tern-up-plugin
```

## Use it

A theme on tern-up is a whole look: a picture of it, and any of a colors file, settings and a background picture. The
colors file is what Tern keeps in its `themes` folder.

In Tern's command palette:

- **Share my theme** takes a picture of your window and shows everything that would be sent. Choose Continue, and your
  browser opens tern-up's form, filled in. You post there, not here. A plugin that your look uses, for its widgets or
  its colors, is listed unless you switch it off. One that can change how Tern looks is asked about. Your other plugins
  stay off. No name of one that is off is sent, with one exception: the colors file you share keeps its own name, also when
  a plugin brought it.
- **Install a theme** takes a link from tern-up: choose “Copy link” on a theme's page and paste it. The picture is the
  author's screenshot. Adjust opacity with the slider where supported, or with − and +. The sample fades the wallpaper
  behind fixed text. Colors and cropping are approximate. If pictures can't load, you can still install.
  Untick **Use this background** to keep your picture and its settings. **View changes** shows the settings before and
  after. Nothing changes before you choose Apply. If the theme has a colors file, you then have 30
  seconds to choose Keep it; otherwise Tern goes back by itself. **Keep this look** does the same as Keep it, by keyboard.
  Widgets of plugins that you don't have are left out, and it says which plugin they need.
- **Undo the last install** goes back, one install at a time, also days later. What you changed yourself since then stays.
- **Turn on install links**, only on Linux, makes your browser show “Open in Tern” on tern-up, which opens themes
  directly. On Windows and macOS links are off, because Tern doesn't handle links without a plugin yet.

Typing “tern-up” there finds one more entry that leads to these.

## Before you trust it

Plugins are programs. They run with your access to this computer, and Tern doesn't hold them back. This one is plain
Luau: no dependencies, nothing to build, and no update by itself. This is all it does.

`<config>` is Tern's settings folder: `%APPDATA%\Tern`, `~/Library/Application Support/Tern` or `~/.config/tern`.
`<data>` is the folder `plugin-data/tern-up` in Tern's state folder.

### Files it reads

| File | When | Why |
|---|---|---|
| `<config>/settings.json` | Share, install, undo | Share picks the settings about looks and keys; the others are only counted. The other two check that Tern saved. |
| `<config>/themes/`, `~/.omp/agent/themes/` | Share, install, undo | The colors file you use, and whether a name is taken |
| `~/.omp/agent/config.yml` | Share | Which theme omp uses, when Tern follows it |
| Your terminal background | Share, undo | To send it if you leave it ticked, and to check it before undoing |
| `plugin.toml` of each plugin in `<config>/plugins/`, also of linked ones | Share, install | Its name, and whether it is there for a theme's widgets |
| `.tern-origin.json` of each of them | Share, install | Where the plugin came from, if it is to be listed |
| `themes/` and the Luau files of each of them | Share | Whether your colors come from it, and whether it can change how Tern looks |
| `last-version` in Tern's state folder | Share | Your Tern version |
| The plugin's own `plugin.toml` | When a window opens | Its version, to say when a newer one is out |
| Names of the files on your Desktop (or home folder) | Share | To find the picture Tern just took |
| Names of pictures on your Desktop, in Pictures and in Downloads | “Use my own picture…” | To offer them. Only the one you choose is opened. |

### Files it writes

| File | When |
|---|---|
| A picture on your Desktop, and on your clipboard | Share. Tern itself takes and saves it. It stays there. |
| `<config>/themes/<name>` | Apply, if the theme has a colors file |
| `<config>/themes/tern-up-trial-<number>` | Apply, for a moment, if you have a colors file of that name: it shows that Tern can read the new one before yours is replaced |
| `~/.tern-up/plugin/<id>-<hash>.webp` | Apply, if the theme has a background picture |
| `<config>/settings.json`, through Tern | Apply and Undo: only the settings you were shown |
| `<data>/kv.json` and `<data>/installs/` | What to go back to, and copies of files that were replaced |

If something fails halfway, it puts everything back. If even that fails, for example because a file became
write-protected, it says which file and where your copy is, and Undo tries again. If Tern can't save your settings on
the way back, it says so, and Undo can be repeated. Undo never overwrites or deletes a file you changed since.

### Servers it talks to

Only `https://tern-up.dev`, and only when you ask:

- Install gets that one theme, a small screenshot and, when available, a small background preview.
  A link can show this preview too, but it can't apply anything. Only Apply downloads the full background,
  and only if you chose to use it.
- Continue in Share sends what the panel shows, together with your system and Tern version. tern-up keeps that as a
  private draft for a short time.

The plugin sends nothing to count what you do. But when you choose Apply with a background selected, tern-up.dev sees
that picture being downloaded and adds one to the theme's public count; to count you only once, it keeps a scrambled
code made from your IP address for about a day, not the address itself. The plugin never logs in or posts for you.

The link to your draft goes to your browser as part of a command. On a Mac or Linux computer that you share, other
accounts could see it there for a moment.

### The program it runs

| Program | When |
|---|---|
| `rundll32.exe url.dll,FileProtocolHandler`, `/usr/bin/open` or `xdg-open`, with a page of tern-up.dev | You go on in your browser: after Continue, or when you ask for a page |

### What an install can and can't do

Themes come from strangers. **A theme's colors file can restyle all of Tern**: hide things, cover them, or show misleading
text. It can't run anything or read what you type. That is why Tern goes back by itself unless you keep such a theme. The
question whether to keep it is drawn so that a theme can hardly change it; if one hides it all the same, just wait. If
something in Tern looks odd after an install, for example a request for a password, undo it.

The plugin checks each theme itself and doesn't rely on the site:

- Only settings about looks and keys are applied, with values in known ranges. Anything else in a theme is left out and
  named before you choose Apply.
- A colors file can't load anything from the internet or from your files, or contain hidden characters.
- The colors file must match its SHA-256, and the background its size and SHA-256.
- Tern has to have read the new colors file before it takes the place of one of the same name.
- Tern's list of icons for programs only takes new entries from you, so a theme's are left out.
- Plugins a theme uses are listed, never installed.

## Update it

The plugin never updates itself. When a newer version is out, tern-up says so in its answers, and the plugin shows one line
with this command:

```sh
tern plugin install github.com/gaenrique/tern-up-plugin --force
```

## Remove it

1. Undo your installs if you want your old look back.
2. If you turned on install links, make your browser forget the plugin on [tern-up.dev/plugin](https://tern-up.dev/plugin).
3. `tern plugin remove tern-up`

Tern keeps the folder `plugin-data/tern-up`; delete it by hand, and `~/.tern-up/plugin` once no background from there is
in use.

## The code

| Where | What |
|---|---|
| [`window.luau`](window.luau) | The commands, and the link |
| [`lib/share.luau`](lib/share.luau) | What is collected, shown and sent |
| [`lib/site.luau`](lib/site.luau) | Everything that goes to or comes from tern-up.dev |
| [`lib/install.luau`](lib/install.luau), [`lib/installs.luau`](lib/installs.luau) | The preview; apply and undo |
| [`lib/programs.luau`](lib/programs.luau) | The programs it runs |
| [`lib/plugins.luau`](lib/plugins.luau) | What it reads of your other plugins |
| [`lib/theme.luau`](lib/theme.luau), [`lib/picture.luau`](lib/picture.luau) | The checks of colors files and pictures |
| [`generated/`](generated) | The site's list of allowed settings, made from the site's own code. Not edited here. |
| [`ui/`](ui) | How the panels look. No access to files, programs or the network. |

To test, with Tern and Python 3.12 and nothing else:

```sh
python tests/run.py               # everything, in Terns of its own
python tests/run.py share links   # only these
```

The tests use a pretend tern-up on your own computer, never your settings, and on Windows not your clipboard either. That
other address needs `TERN_UP_TEST_SITE` in the environment Tern starts with, only takes this computer's own address, and
shows on every panel.

Code: [MIT](LICENSE).
