# Donkey Hours / 小驴想下班

[简体中文](README.md) · [Download source ZIP](https://github.com/TCoherence/hourly-rate-tracker/archive/refs/heads/main.zip) · [Quick start](#quick-start) · [Mac development preview](macos/README.md) · [Changelog](CHANGELOG.md)

**“Five more minutes, then I’m done.” How many hours did that add up to this week?**

Donkey Hours is an open-source work tracker for Mac. Use VPN status as a starting point, fix the gaps in a calendar, and see what a fixed salary works out to across the hours you logged. Your pay and work history stay on your Mac.

![Donkey Hours in dark mode, showing monthly work hours and actual and theoretical hourly rates](assets/dashboard-demo-en.png)

*Dashboard in demo mode. All pay and hours are fictional.*

## Quick start

**Take a look.** [Download the source ZIP](https://github.com/TCoherence/hourly-rate-tracker/archive/refs/heads/main.zip), unzip it, and open `preview.html`. The offline demo runs in a browser without Python. Try switching date ranges and exploring the trends.

**Track your own hours.** You’ll need macOS and Python 3.10 or newer. Donkey Hours runs on the Python standard library.

1. Double-click `start-hourly-rate.command` or run `python3 launcher.py` from the project folder. The launcher opens an authorized local dashboard.
2. Add hours in Work History. For automatic tracking, choose a VPN status source in Settings and enable tracking.
3. To see hourly rates, set your annual salary, currency, and standard daily hours. Enter an effective date when your pay changes so earlier days keep their applicable salary.

The collector keeps running after you close the browser. Double-click `stop-hourly-rate.command` to stop it. For browser authorization, alternate browsers, and launch at login, see the [user guide (Chinese)](docs/USER_GUIDE.md#启动与停止).

## See what the hours add up to

- **Find the busy days.** Explore daily charts for work hours and hourly rates, or scan the calendar heatmap.
- **Fix the record.** VPN status is a starting point. Add offline work, split or merge intervals, and review gaps directly in the calendar.
- **Use your own work calendar.** Set paid holidays, working days, and salary effective dates. Hide pay and hours independently while keeping the calendar and trends visible.

Say a workday earns **$800** in allocated salary. At **8 logged hours**, that works out to **$100/hour**. Add **2 hours** on a weekend day with no fixed pay in the same period, and the rate becomes **$80/hour**. [Calculation rules (Chinese)](docs/USER_GUIDE.md#如何计算) · [Animated example](docs/assets/how-it-works.gif)

## Meet the desktop donkey

The Mac development preview puts today’s hours, rates, and pause button in a floating window. Click the donkey for details. Drag it to a screen edge and move the pointer away to watch it pack up and tuck itself in. You can bring it back from the menu bar.

![The donkey types, packs up, and tucks into the screen edge with its head and laptop still visible](docs/assets/pet-docks.gif)

The menu-bar app and floating window are available as a [build-from-source preview](macos/README.md). The interface supports English and Simplified Chinese. Animations follow the macOS Reduce Motion setting.

Still deciding whether to call it a day? The donkey has already packed. With a seven-hour workday and the default settings, it packs at hour seven, flashes a low battery at nine, and slumps over at eleven. Only today's recorded work counts. The timer keeps running. Adjust the two overtime milestones and the pace of the animations in **Appearance**.

Open **Appearance** to try the original donkey, Office Cat, Rainy Café, Jungle Monkey, Blue Sky Pup, or Aurora Penguin. Click **Next action** to see each pet at work or on a break. Mix and match palettes and pets, or import your own ZIP pack. [Office Cat example source](static/appearance/cat) · [Theme development guide](docs/APPEARANCE.md)

## Where is my data?

Work History keeps the last 20 manual changes for each date. Open **Edit history** to compare edits, restore an earlier entry, or clear that day's history. JSON and SQLite backups include old notes from those edits.

Pay, hours, and corrections live in local SQLite storage. The default directory is `~/Library/Application Support/HourlyRate/`. The dashboard runs on a local address and requires no account. Use SQLite or JSON for backup and restore, or CSV for daily totals. The [data guide (Chinese)](docs/USER_GUIDE.md#数据传到哪里) also covers exports and moving older data directories.

Automatic tracking starts off. You can enable it with a macOS system VPN or a read-only status script you supply. Failed checks and sampling gaps stay marked as unknown so you can review them later. [Status script guide (Chinese)](docs/USER_GUIDE.md#本机状态脚本)

## Development and contributions

[User guide (Chinese)](docs/USER_GUIDE.md) · [Architecture](docs/ARCHITECTURE.md) · [Development and tests (Chinese)](CONTRIBUTING.md#本地开发) · [TODO (Chinese)](TODO.md) · [Version](VERSION) · [MIT License](LICENSE)

Ideas, bugs, and patches are welcome. [GitHub Issues](https://github.com/TCoherence/hourly-rate-tracker/issues)
