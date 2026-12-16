# To do

Ideas and improvements that are agreed but not planned in detail yet. Larger work gets its own
plan in `docs/` (see [orphans-plan.md](orphans-plan.md) and [cleanup-plan.md](cleanup-plan.md)).

## Ideas, not agreed yet

- **OpenTelemetry (2026-12-12):** offer byte-hunter's figures as metrics, so they show up in the tools a site
  already monitors with (Prometheus, Grafana, an OpenTelemetry collector). The route is IRIS's own, no Python and no
  exporter of our own: an application metrics class (a subclass of `%SYS.Monitor.SAM.Abstract` with `GetSensors` and
  `SetSensor`, registered with `SYS.Monitor.SAM.Config.AddApplicationClass`). What the docs say
  (docs.intersystems.com, checked 2026-12-12):
  - **`/api/monitor/metrics`** (Prometheus format) shows application metrics on every platform; documented in 2022.1
    and 2024.1 already, so it covers the README's minimum.
  - **OpenTelemetry export** is built in since 2024.3 (metrics and structured logs; traces since 2025.1), over
    OTLP/HTTP to `OTEL_EXPORTER_OTLP_ENDPOINT`, switched on with `OTELMetrics` and `OTELLogs` in the CPF (off by
    default, `OTELInterval` 10 s). It sends "all of the metric events that the /api/monitor API collects (including
    your custom application metrics)", so ours would go along. Not on 2022.1 to 2024.1, and "not available for macOS,
    Windows, and AIX" (2025.1 and 2026.1 docs): Windows sites only get `/api/monitor/metrics`.
  - **Traces** go through `%Trace.TracerProvider` and `%Trace.Tracer` (`StartSpan`): a scan or a deletion as a
    span, from 2025.1 on Linux. Probably not worth it at first.

  Plan in two steps:
  1. **Application metrics class:** `GetSensors` reads the latest snapshot and orphan scan and reports them with
     `SetSensor`; they show in `/api/monitor/metrics` on every platform from 2022.1. Candidates: database size and
     free space, orphan bytes per kind and confidence, and the age and status of the last snapshot and orphan scan.
     Never scanned live (the metrics are read every few seconds). Tested in dev by calling `GetSensors` directly.
  2. **OpenTelemetry:** mostly configuration, since IRIS's export takes application metrics along: the site switches
     on `OTELMetrics` and sets `OTEL_EXPORTER_OTLP_ENDPOINT` (an environment variable read at IRIS start, so not
     something byte-hunter can set). Tested end to end in dev (2026.1 on Linux) with an OpenTelemetry collector
     container in docker-compose. Our own code only for traces, later if at all.

  The installer checks what is possible and reports it, never blocks the install (the metrics work everywhere):
  the export by capability, not version number (`##class(%Dictionary.CompiledClass).%ExistsId("SYS.Monitor.OTel")`),
  the OS with `$system.Version.GetOS()` (Windows or UNIX) and `$zversion` (macOS and AIX apart from Linux). `/status`
  and the dashboard show it, for example "metrics: yes, OpenTelemetry export: not on Windows".

  Still to decide:
  - **On or off by default:** registering the class changes `/api/monitor/metrics` for the whole instance. Proposal: a
    setting, off by default and switched on by hand (byte-hunter is read-only by default too); switching it on
    registers the class (`AddApplicationClass`), off and uninstalling remove it (`DeleteApplicationClass`).
  - **What it shows:** `/api/monitor` is unauthenticated by default in IRIS. Database names and sizes, but no global or
    class names in the labels: they tell something about the site and would give far too many series. Labels per
    database and orphan kind only.

Nothing else open at the moment. The DICOM data of step 7 (0.25.0) is in [cleanup-plan.md](cleanup-plan.md), with the
measurements from the customer and the line to count leftover keys by hand.
