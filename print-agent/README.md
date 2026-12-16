# Atrium Print Agent (Go)

Lightweight local print agent for **Brother QL-820** (DK-1234 60mm × 86mm die-cut name badges).
Connects to the Atrium Rails server over **SSE** (with automatic **polling failsafe**), claims badges for its configured campus location (`elementary`, `secondary`, or `gate`), and prints them silently to the USB-attached Brother printer.

## 1. Running Locally on macOS (Dev)

Find your Brother printer queue name:

```bash
lpstat -p
```

Run the agent against your local Rails server:

```bash
cd print-agent
mise exec -- go run . \
  --server http://localhost:3000 \
  --location elementary \
  --printer "Brother_QL_820NWB"
```

*(Add `--dry-run` to save PDFs to `/tmp` without using labels.)*

## 2. Building for Windows (Prod)

Cross-compile a single static Windows binary from your Mac:

```bash
just print-agent-build-windows
# Output: print-agent/dist/atrium-print-agent.exe
```

## 3. Installing as a Windows Service (One per Location)

On each location's Windows PC (`elementary`, `secondary`, `gate`):

1. Install the **Brother QL-820** Windows driver and set the default paper size to **60mm × 86mm (DK-1234)** in *Printer Properties → Printing Preferences*.
2. Create a folder `C:\AtriumPrintAgent\` containing:
   - `atrium-print-agent.exe`
   - Portable `SumatraPDF.exe` (download the portable 64-bit zip from [sumatrapdfreader.org](https://www.sumatrapdfreader.org/download-free-pdf-viewer) and extract `SumatraPDF.exe` here)
   - `config.json` (copy from `config.example.json` and set `server_url`, `location`, and exact Windows `printer_name`)
3. Open **Command Prompt or PowerShell as Administrator** in `C:\AtriumPrintAgent\` and install + start the Windows Service:

```powershell
.\atrium-print-agent.exe install
.\atrium-print-agent.exe start
.\atrium-print-agent.exe status
```

To stop or remove the service later:

```powershell
.\atrium-print-agent.exe stop
.\atrium-print-agent.exe uninstall
```

Verify the location shows **Online** and click **Test Print** in **Atrium Admin → Tools**.
