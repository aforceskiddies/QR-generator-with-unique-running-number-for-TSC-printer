# TDC Label Print

Web app that issues unique-ID QR labels and prints them to a **TSC TE200** (USB) through a small local helper.
Hosted on a remote server; each printing PC runs a downloadable helper (no installation).

Live: http://kllvdckamhsdev01.tim.ti.com:8765

## How it works
1. The user opens the page and downloads/runs the print helper (one `.bat`, nothing to install).
2. The page detects the helper, lists the Windows printers and the user picks the TSC printer.
3. The user enters **Part number**, **Lot / batch number** and **Qty** (1-100) and clicks **Get ID**.
   The server reserves that many consecutive IDs for the part number and the page shows the QR preview.
4. **Print** sends one TSPL label per ID to the helper, which writes it to the printer queue as RAW data.

Page layout: three columns. Left, a picture that swaps from `assets/helper-off.jpg` to `assets/helper-on.jpg` when
the helper is detected. Middle, the inputs. Right, a step-by-step flow that highlights progress. Stacks to one
column on phones.

## Label and ID format
| Item | Format |
|---|---|
| Unique ID | `partnumber-NNN`, e.g. `4200001-001` (3 digits) |
| QR contents | `partnumber-NNN,lotbatch-NNN,YYYY/MM/DD,18000` |
| Date | the browser's date when Get ID is clicked |
| Label | 50 x 15 mm, 3 mm gap, TSPL, 203 dpi. QR (cell 3) at left, the QR text on 3 lines at right |

- One counter **per part number**, stored in `counters.json` on the server. Part and lot numbers accept letters,
  digits and `-` only (1-32 characters), so `_` and `,` cannot break the QR.
- **Max 999 IDs per part number.** After that the server refuses (HTTP 409) instead of issuing a 4-digit ID.
- The server reserves a whole batch in one step, so simultaneous users never receive the same number.
  If a print fails after Get ID, the IDs are kept for a retry; IDs that are issued but never printed are skipped.
- The TSPL template is the `TEMPLATE` constant in `index.html` (not editable on the page).

### Resetting a counter
Stop the server, edit `counters.json` (`{"4200001":37}` = last issued number), start the server again.
Set a part to `0` (or delete its entry) to restart at `001`; `{}` resets everything. The server only reads
the file at startup, so editing it while the server runs gets overwritten.

## Print helper (per PC)
A USB printer is not a COM port, so a browser cannot reach it directly. The helper is one PowerShell script
wrapped in a `.bat` (`helper/TDC-Print-Helper.template.bat`); PowerShell is built into Windows.

Per PC, once:
1. Install the **TSC TE200 Windows driver** (the printer must appear in Settings > Printers).
2. Open the web app, click **Download print helper**, double-click the file, keep its window open.
   Windows SmartScreen may warn about a downloaded `.bat`: More info > Run anyway.
3. Press **Refresh printers** and choose the TSC printer.

- The server fills in the site's own address when the file is downloaded, so the helper only accepts requests
  from that page. Behind a reverse proxy set `PUBLIC_ORIGIN=https://your.site` on the server.
- It listens on `127.0.0.1:9101` only, and rejects other websites, spoofed hosts and unknown printers.
- Starting a second copy says "already running" (or names the conflict) instead of failing.
- Needs the PC to reach the server's address. A corporate policy blocking PowerShell scripts would stop it.

## Run the server
    node server.js                         # http://localhost:8765, no dependencies at runtime (Node 18+)

Environment variables: `PORT` (default 8765), `COUNTERS` (counter file, default `counters.json`),
`PUBLIC_ORIGIN` (address baked into the downloaded helper).

### Deployment (current)
Server `kllvdckamhsdev01.tim.ti.com`, folder `~/workspace/leadframe_qr`, Node 20 at `~/.local/bin/node`.
Started with no process manager:

    cd ~/workspace/leadframe_qr
    PORT=8765 PUBLIC_ORIGIN=http://kllvdckamhsdev01.tim.ti.com:8765 nohup node server.js > server.log 2>&1 &
    echo $! > server.pid
    # stop:  kill $(cat server.pid)

It survives closing SSH but **not a reboot or crash**. The login shell there is `csh`, so wrap scripts in `bash -c`.
Files to upload: `index.html`, `server.js`, `vendor/qrcode.js`, `assets/*.jpg`, `helper/TDC-Print-Helper.template.bat`,
`package.json`. Never overwrite the server's `counters.json`.

## Status
Done: ID service, QR preview, USB printing through the helper, three-column page, hosted on the remote server.

Not built: reprint (resend a printed ID without a new one), login (anyone who can reach the port can issue IDs),
HTTPS, auto-restart after a reboot. BarTender is out of scope.

Known limits:
- Plain `http`. Chrome/Edge allow the page to call the local helper; stricter browsers (Firefox) may need HTTPS.
- Text lines are 23 characters max on the label (the page warns in the log); very long part/lot numbers also
  enlarge the QR beyond the 15 mm height.
- Tested on Edge only. Printing was proven on a real TE200 from the local page; the hosted page has been tested
  with the print call intercepted.

## Tests (dev only)
    npm install
    # throwaway server on a test port with its own counter file (never touches counters.json):
    PORT=8799 COUNTERS=test-counters.json node server.js
    node scripts/test-api.js        # 100+ concurrent requests: unique, gapless, per-part counters, bad input, 999 limit
    # for the flow test, download the helper from http://localhost:8799/download/helper and run it, then:
    node scripts/check-flow.js      # page + real helper; the /print call is intercepted so nothing prints
    node scripts/decode-qr.js       # scans the QR preview back and prints the decoded text

`scripts/check.js` is an older render check from the first prototype and may not match the current page.
