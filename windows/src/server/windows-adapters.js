// Asks Windows about its real network adapters and their routers, which Node can not do. One
// PowerShell stays running and reports every few seconds.
import { spawn } from "node:child_process";
import { createInterface } from "node:readline";
import { join } from "node:path";

/** An older report is not trusted: the laptop could be somewhere else by now. */
export const STALE_AFTER = 15000;

// Only single quotes, so the script passes through the command line unchanged. `-Physical` leaves
// out VirtualBox, Hyper-V, VPNs and Tailscale.
const SCRIPT = `
$ErrorActionPreference = 'SilentlyContinue'
while ($true) {
  $list = @(foreach ($adapter in Get-NetAdapter -Physical | Where-Object Status -eq 'Up') {
    $route = Get-NetRoute -InterfaceIndex $adapter.ifIndex -DestinationPrefix '0.0.0.0/0' |
      Sort-Object RouteMetric | Select-Object -First 1
    $mac = $null
    if ($route) {
      $mac = (Get-NetNeighbor -InterfaceIndex $adapter.ifIndex -IPAddress $route.NextHop).LinkLayerAddress
    }
    @{
      ips = @(Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 | ForEach-Object IPAddress)
      gateway = $route.NextHop
      mac = $mac
    }
  })
  [Console]::Out.WriteLine((ConvertTo-Json -Compress -Depth 4 -InputObject $list))
  Start-Sleep -Seconds 3
}
`;

/** Null if the line is not a report. */
export function parseReport(line) {
  try {
    const list = JSON.parse(line);
    if (!Array.isArray(list)) return null;
    return list.map((adapter) => ({
      ips: [adapter?.ips ?? []].flat().filter((ip) => typeof ip === "string"),
      gateway: typeof adapter?.gateway === "string" ? adapter.gateway : null,
      mac: typeof adapter?.mac === "string" ? adapter.mac : null,
    }));
  } catch {
    return null;
  }
}

/** `onReport` is called after every report. Without reports, there are no adapters. */
export function watchAdapters(onReport = () => {}) {
  const program = join(process.env.SystemRoot ?? "C:\\Windows", "System32", "WindowsPowerShell", "v1.0", "powershell.exe");
  let adapters = [];
  let time = -Infinity;
  let child;
  let restart;
  let isStopped = false;

  const start = () => {
    child = spawn(program, ["-NoProfile", "-NonInteractive", "-Command", SCRIPT], {
      stdio: ["ignore", "pipe", "ignore"],
      windowsHide: true,
    });
    createInterface({ input: child.stdout }).on("line", (line) => {
      const report = parseReport(line);
      if (!report) return;
      adapters = report;
      time = performance.now();
      onReport();
    });
    child.on("error", () => {});
    child.on("close", () => {
      if (!isStopped) restart = setTimeout(start, 5000);
    });
  };
  start();

  return {
    adapters: () => (performance.now() - time < STALE_AFTER ? adapters : []),
    hasReported: () => time > -Infinity,
    stop() {
      isStopped = true;
      clearTimeout(restart);
      child.kill();
    },
  };
}
