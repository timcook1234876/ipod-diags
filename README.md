# iPod touch 5 Diagnostics

Checks the health of a 5th generation iPod touch over USB from a Mac, and makes an easy-to-read report. It only reads. It doesn't erase, restore, update or change settings on the iPod.

## Quick start

Paste this into Terminal:

```
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/timcook1234876/ipod-diags/main/setup.sh)"
```

It installs what's missing (Homebrew, libimobiledevice and Apple Configurator), downloads the script to `~/ipod-diags`, waits for the iPod, runs the checks and opens the report. You can run it again safely.

It may ask for your Mac password, and the App Store may ask you to sign in or click **Get**. Keep the iPod unlocked and tap **Trust** if it asks.

After the first time, you can just run:

```
bash ~/ipod-diags/ipod-diags.sh
```

## What you need

- A Mac (the current Apple Configurator needs macOS 15.7 or later)
- A Lightning cable that carries data, not a charge-only one

## What it checks

| Section | What you get |
|---|---|
| Summary | Each check marked GOOD, CHECK, PROBLEM or NO DATA, worst first |
| Battery | Capacity left, charge cycles, temperature, voltage, charging state |
| Storage | Space used and free, what's using it, flash details |
| Crashes | Kernel panics and their cause, unexpected restarts, low memory, which apps crash most |
| Live log | Error counts, which parts of iOS log them, most common errors |
| Device | Model, iOS version, activation, network, security and management |
| Apps | Every installed app and its version |

What shows up depends on what the iPod shares. Missing items are left out or marked NO DATA.

## Options

| Option | What it does |
|---|---|
| `-s 60` | Record the live log for 60 seconds (default 20, `0` skips it) |
| `-o ~/Documents` | Save the report folder somewhere else |
| `-a` | Allow other iPhone, iPad and iPod models |
| `-i` | Show full serial numbers and IDs in the report |
| `-n` | Don't open the report at the end |
| `-h` | Show help |

To use options with the quick start command, add them after `--`, like this: `... setup.sh)" -- -s 60`

## What gets saved

Each run makes an `iPod-diags-<date>` folder on your Desktop:

| File | Contents |
|---|---|
| `report.html` | The readable report. Start here. |
| `report.txt` | The same report as plain text |
| `raw/` | Everything the iPod returned |
| `crash-logs/` | Copies of the crash logs |

## Privacy

- Nothing is uploaded. Everything stays on your Mac.
- Email addresses are removed from every saved file.
- Serial numbers and IDs are hidden in the reports unless you use `-i`.
- The `raw` and `crash-logs` folders still hold full IDs and can hold other personal details. Share the report, not those folders.
- The report shows the iPod's name and its installed apps.

## If it doesn't work

- **No device found:** unlock the iPod, try another cable or port, and approve the accessory prompt on the Mac.
- **Lots of NO DATA:** unlock the iPod, tap **Trust**, and run it again. `raw/errors.txt` shows what failed.
- **Not a 5th gen iPod touch:** the script looks for model `iPod5,1`. Use `-a` for anything else.
- **More than one matching device:** leave only one plugged in.

## Good to know

- Most checks need the iPod to start up normally.
- Touch, screen, buttons, sound and cameras can't be tested over USB. The report has a checklist for those.
- This doesn't open Apple's internal diagnostics screen.
- The scripts were tested with simulated devices, not yet with a real iPod.
