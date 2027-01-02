# iPod touch 5 Diagnostics

Checks an iPod touch (5th gen) over USB from a Mac and opens an easy-to-read report. Read-only: it never changes the iPod.

Needs macOS Catalina or later.

## Set up and run

Plug in and unlock the iPod, then paste this into Terminal:

```
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/timcook1234876/ipod-diags/main/setup.sh)"
```

Enter your Mac password if asked, and tap **Trust** on the iPod.

## Run it again

```
bash ~/ipod-diags/ipod-diags.sh
```

| Add | To |
|---|---|
| `-c` | Show only the SysCfg values |
| `-s 60` | Record the live log for 60 seconds |
| `-i` | Show full serial numbers in the report |
| `-h` | See all options |

## What you get

A folder on your Desktop with:

- `report.html`: battery, storage, crashes, errors and device info
- `syscfg.txt`: serial numbers, model, region and other factory values, in full
- `raw` and `crash-logs`: everything the iPod returned

If the iPod shares its whole SysCfg, you get every key, including calibration. If not, you get the values iOS reports one by one.

## Privacy

Nothing is uploaded, and email addresses are removed. Share only the report files, because the rest shows full serial numbers.

## Not working?

Unlock the iPod, tap **Trust**, try another cable, and run it again.

Tested with simulated devices only, not yet on a real iPod or Catalina Mac.
