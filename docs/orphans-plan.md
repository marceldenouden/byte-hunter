# Plan: orphan detection (phase 1, read-only)

Status: step 1 done: counter history (0.7.3), API, engine, analyzer A, REST, terminal (0.8.0), Orphans tab (0.9.0).
Step 2 done: analyzer B (0.10.0). Step 3 done: analyzer C (0.11.0). Step 4 done: analyzer D and stream
folders in the Overview (0.12.0). Step 5 done: analyzer E (0.13.0). Phase 1 is complete.

## Context

Disk space grows in two ways that nobody notices: data that nothing references any
more, and streams that are never cleaned up. Phase 1 finds this space and sizes it.
It is **read-only** and never deletes anything, so it is safe to run on production.
Cleanup is phase 2, a separate plan with its own safeguards.

Decisions:
- The orphan scan is **separate from the sizing snapshots** and runs on demand or on a schedule.
- Phase 1 detects only.
- Minimum age: **configurable to 7, 31, 180 or 365 days** (week, month, half-year, year). The default is **31 days**.
- Analyzers are delivered in this order: interop bodies, deleted-class globals, global streams, file streams, the IRIS BI change log.
- Both the sizing scan and the orphan scan get a **public API**, so they can be run from code and scheduled with the Task Manager.

Facts checked on IRIS for Health 2026.1:
- **Purge defaults:** `Ens.MessageHeader.Purge` and the purge task `Ens.Util.Tasks.Purge` both default to `BodiesToo = 0`. Every default purge leaves its bodies behind.
- **Header to body:** `Ens.MessageHeader` has an index on `MessageBodyId` and a bitmap index on `MessageBodyClassName`. Checking whether a header points to a body is an index lookup.
- **HL7 batch children** point to their parent through `ParentId` / `TopParentId`.
- **Business process instances** (`Ens.BusinessProcess`) carry a `%SessionId`.
- **Stream references:** an embedded stream property stores only the stream ID, but SQL returns the full reference (ID, class, location). Marking does not have to read stream data.
- **Default stream locations:** standalone global streams go to the shared `^CacheStream`. File streams go to `<database folder>/stream/file*.stream`.
- **Extent catalog:** `%ExtentMgr.GlobalRegistry` records which extent used which global.

## Core design decisions

1. **Mark and sweep, keyed by physical location.** First collect everything that is still
   referenced across *all* namespaces, keyed by database plus global, or by database plus
   folder for files. Then sweep the storage. A database shared by several namespaces can only
   be judged once the references from all of them are known.
2. **Proving the minimum age.** Most objects and streams carry no timestamp, so each analyzer proves age a different way:
   - **interop bodies:** from the creation time of the headers;
   - **IDs and streams:** from a new **counter history** in every snapshot. Every ID counter and
     stream counter (for example `^Pkg.ClsD` and `^Pkg.ClsS`) is recorded per snapshot. Anything
     with an ID at or below a counter value recorded at least *minimum age* days ago is at least
     that old;
   - **file streams:** from the file's modification time;
   - **deleted-class globals:** from snapshot history.

   If age cannot be proven, the finding is reported as *age unknown* and not counted as an
   orphan. The counter history needs snapshots that are at least *minimum age* old. That is why
   counter history ships in the first PR: collection starts as early as possible.
3. **Confidence:** every finding is *high*, *medium* or *low*, with a written reason.
4. **Space:** exact where possible (whole globals, files, stream chunks). Otherwise an estimate,
   count × bytes per object from the class statistics, marked as an estimate.
5. **Strictly read-only:** analyzers write only to byte-hunter's own tables and to process-private
   globals. Code that runs inside an analysed namespace only calls its own class and `%` classes,
   because byte-hunter is usually not installed in that namespace.

## Minimum age setting

- **Allowed values:** 7, 31, 180 and 365 days, shown as *a week*, *a month*, *half a year* and *a year*.
  The default is 31 days.
- **Instance default:** `do ##class(isc.bytehunter.Config).Set("OrphanMinAgeDays", 180)`.
  `Config.Set` rejects other values.
- **Per scan:** each scan can override the default through the API, the REST call, the task setting
  or the dropdown in the dashboard. Every entry point validates the value against the allowed list.
- The value used is stored with the scan, so the findings can always be interpreted.

## Public API and scheduling (sizing scan and orphan scan)

`isc.bytehunter.API` becomes the supported entry point for code. Internal classes such as
`Collector` and `orphans.*` can change between versions; the API class is kept stable and
documented in the README. Options are passed as a `%DynamicObject`, so new options can be added
without changing method signatures. Every method returns a `%Status`.

```objectscript
// sizing scan: wait = 1 runs in the current process, wait = 0 starts a background job
set sc = ##class(isc.bytehunter.API).Scan(.snapshotId, {"mode": "fast", "wait": 1})
set snapshot = ##class(isc.bytehunter.API).GetSnapshot(snapshotId)        // %DynamicObject: status, progress, totals

// orphan scan
set sc = ##class(isc.bytehunter.API).OrphanScan(.scanId, {
    "minAgeDays": 31,                      // 7, 31, 180 or 365; default from Config
    "namespaces": ["USER", "HSCUSTOM"],    // default: all namespaces with their own data
    "analyzers": ["interop"],              // default: all
    "wait": 1
})
set result = ##class(isc.bytehunter.API).GetOrphanScan(scanId)             // %DynamicObject with findings

// is a scan running?
write ##class(isc.bytehunter.API).IsRunning("scan"), ##class(isc.bytehunter.API).IsRunning("orphans")

// schedule with the Task Manager, daily or weekly
set sc = ##class(isc.bytehunter.API).Schedule("scan", {"frequency": "daily", "time": "02:00", "mode": "fast"}, .taskId)
set sc = ##class(isc.bytehunter.API).Schedule("orphans", {"frequency": "weekly", "day": "sunday", "time": "03:00", "minAgeDays": 31}, .taskId)
```

**Task Manager tasks.** Both tasks appear under *New Task* in the Management Portal, so they can also be set up by hand:
- `isc.bytehunter.Task` (existing, sizing scan): Mode and RetentionDays.
- `isc.bytehunter.orphans.Task` (new): MinAgeDays (a dropdown of week / month / half year / year,
  default month), Namespaces, Analyzers and RetentionDays.

Further rules:
- `Schedule` supports `daily` and `weekly` (with `day`) and replaces the current daily-only
  `Task.Schedule`. The old method stays as a thin wrapper, for compatibility.
- **Only one at a time:** only one sizing scan and one orphan scan can run at once. A second call returns
  an error status (or HTTP 409 through REST), never a second job.
- **Retention:** scheduled runs apply the retention setting for their kind. Snapshots and orphan scans are kept separately.

## Data model (new)

- **`data.CounterHistory`** (done in 0.7.3), filled by every snapshot but not part of one: a row for a
  database and counter location whenever the counter is new or its value changed, with Kind (`id` /
  `stream`), the extent root class, a namespace that sees it, the value and when it was read
  (`ReadAt`). `ValueAt(database, location, time)` gives the value from the latest row at or before a
  time. Only non-system databases, and only counters that have handed out an ID. `^CacheStream` is
  recorded without a class.
  - A counter can be higher than the highest stored ID (saving streams hands out IDs that are not
    kept), never lower, which is what the age proof needs.
  - A counter can go back to 0 when an extent is killed (`%KillExtent`). IDs at or below an old value
    are then reused, so the age proof must check that no lower value was recorded since.
  - **Retention:** `CounterRetentionDays` (default 400, so a year can be proven), applied by the daily
    task. Purging keeps each counter's latest row before the cutoff, so the value at the cutoff stays known.
  - On the test server (2026-10-23) the first scan stored 867 counters, about 100 KB; later scans store only the
    counters that moved.
  - Replaces `data.CounterStat` of 0.7.2, which stored every counter with every snapshot and was
    deleted with it. Its rows were not carried over.
- **`data.OrphanScan`:** start and end time, status, progress, options (minimum age, namespaces,
  analyzers), the snapshot used for sizes, and an error message.
- **`data.OrphanFinding`:** scan, analyzer, kind, namespace, database, target (class / global /
  folder), count, bytes, whether the size is exact, confidence, how age was proven, and notes.
- **Full candidate lists** are kept in `^isc.bytehunter.Orphans(scan, finding, key) = bytes` and deleted
  together with the scan. This is compact even with millions of IDs, and phase 2 needs the full list anyway.
  Measured on the test server (2026-10-26): 1.4 MB per scan for 129,171 orphans, so weekly scans with 90 days of
  retention take about 18 MB. If that grows too much: keep the lists only for the latest few scans.
- **Configuration:** `OrphanMinAgeDays` (default 31) and `OrphanRetentionDays`.

## Scan engine

- `isc.bytehunter.orphans.Scanner` has `Start(options)` (background job) and `Run(options)` (foreground),
  like `Collector`. It has its own lock, reports progress and can be cancelled.
- **Phases:** mark references in all namespaces, run each analyzer's sweep, store findings and candidates.
- **Analyzers** subclass `isc.bytehunter.orphans.Analyzer`, which has `Mark(...)`, `Sweep(...)` and a description.

## Analyzers

### A. Interop (`orphans.Interop`), interop-enabled namespaces only

1. **Bodies without a header.**
   - **Body classes:** the distinct `MessageBodyClassName` values, the subclasses of
     `Ens.Request`, `Ens.Response` and `Ens.MessageBody`, the virtual documents (`EnsLib.HL7.Message`, X12, XML,
     EDIFACT), and `Ens.StreamContainer` / `Ens.StringContainer`.
   - **Sweep:** for every body ID, look up the header index for that ID and check the class name.
   - **Age:** the body ID must be at or below the highest body ID of that class among headers
     older than the minimum age. If no such header exists, fall back to the counter history.
   - **Not orphans:** HL7 batch children whose top parent still has a header, and bodies referenced from
     live persistent objects, such as an `Ens.BP.Context` of a business process.
   - **Confidence:** high for Ens subclasses and virtual documents, medium for other persistent classes used as bodies.
2. **Headers without a body.** Little space, but broken data.
3. **Business process instances** whose session has no headers any more.

Log tables (event log, IO log, rule log) are about retention, not orphans. They are optional, as a later addition.

### B. Deleted-class globals (`orphans.DeletedClasses`)

- **Candidates:** Unattributed globals in non-system databases that are seen by none of the namespaces using that database.
- **Confidence:** high if `%ExtentMgr.GlobalRegistry` names a class that no longer exists. Medium if only the
  name looks like class storage (`^Pkg.ClsD/I/S/C`, or extent-set names like `^EW3…`).
- **Age** comes from snapshot history. The size is exact, from the global's own statistics.

### C. Global streams (`orphans.GlobalStreams`)

- **Mark:** read every stream property of every persistent class in every namespace through SQL:
  embedded properties, `%Stream.Object` references and streams in serial classes. Record each as physical location plus ID.
- **Sweep:** walk the top-level IDs of every stream global: the classes' `StreamLocation`, `^CacheStream`,
  and every location found while marking. Orphans are unmarked IDs at or below a counter value from at least the minimum age ago.
- **Size** comes from the chunk count and the last chunk's length; the node layout needs checking during implementation.
  Global streams are stored compressed (checked 2026-10-21: a chunk of 32,000 spaces took 30 bytes), so the size
  must come from the stored node lengths, not from the stream's `Size`.
- **Confidence:**
  - *high*: a location only one class writes to;
  - *medium*: shared locations (`^CacheStream`, or targets of `%Stream.Object` references);
  - *low*: classes with stream collections, which the mark cannot fully cover.
- **Streams held only by orphan bodies** (for example `Ens.StreamContainer`) are reported as "freed when
  the orphan bodies are purged", not counted twice.

### D. File streams (`orphans.FileStreams`)

- **Mark:** the file names in file stream properties, as normalised paths.
- **Sweep:**
  - the stream folders of the databases (`Config.Databases.StreamLocation`, default `<db>/stream`)
  - the IRISTEMP stream folder
  - every folder found while marking
- **Orphans** are unmarked files with a modification time older than the minimum age. The size is real disk space.
- **The other direction:** references to missing files are reported as broken streams.
- The Overview gets a "stream folders" line, because this space lies outside IRIS.DAT.

### E. IRIS BI change log (`orphans.DSTime`)

Already in 0.3.x: `^OBJ.DSTIME` is categorised Analytics, and the Namespace tab, the REST API
(`/namespaces/:ns/dstime`) and `Report.DSTime` count its pending changes per class, with the cubes
based on each class.

- **Candidates:** the entries of classes for which no cube exists in any namespace that keeps
  `^OBJ.DSTIME` in the same database, and of classes that no longer exist. They are never processed.
- **Count in the database itself** as well, not only through one namespace: on a HealthShare test server
  (2026-10-16) `^OBJ.DSTIME` is split over HSAUDIT and the namespace's own database by a subscript
  mapping and shared by 18 namespaces. Counting through one namespace misses entries under subscripts
  that only other namespaces see.
- **Confidence:** high for classes that no longer exist, medium for classes without a cube (a cube can
  be added later and would then process them).
- **Cleanup** (phase 2) kills that class's subtree.

## REST, UI and terminal

- **REST:** `POST/GET /orphans/scans` (`{"minAgeDays": 31, "namespaces": [...], "analyzers": [...]}`),
  `GET /orphans/scans/:id`, `GET /orphans/scans/:id/findings`, `GET /orphans/findings/:id/candidates?format=csv`.
  The REST layer calls `isc.bytehunter.API`, so code, tasks and the dashboard behave the same.
- **New "Orphans" tab:**
  - **controls:** a scan picker, plus a "Run orphan scan" button with an *older than* dropdown
    (a week / a month / half a year / a year, default a month), a namespace choice, and progress while it runs;
  - **tiles:** reclaimable space in total and how much of it is high confidence;
  - **chart:** reclaimable space per analyzer and kind. Confidence is shown on an ordinal colour scale, always with text labels;
  - **findings table**, sortable;
  - **detail per finding:** sample candidates, the reason for the confidence level, and a CSV download of all candidates.
- **Terminal:** `Report.OrphanScan(minAgeDays)` and `Report.Orphans(scanId, namespace)`.

## Tests (namespace BHUNIT)

- **Interop:** enable interop in the test namespace. Create headers and bodies, delete only some headers,
  and add an HL7 batch with children.
- **Streams:** test classes with global and file stream properties. Remove some owners by killing data rows,
  and leave one standalone stream in `^CacheStream`.
- **Deleted class:** create a class, save data, delete the class definition but keep its data.
- **Age:** with `minAgeDays` 7, check that the age proof (header time, counter history, file
  modification time) excludes candidates that are too young. Check that `Config` and the API reject values other than 7/31/180/365.
- **API:** `Scan` and `OrphanScan` with `wait` 0 and 1, `IsRunning`, the error on a second
  concurrent call, and `Schedule` creating a daily and a weekly task with the right settings.
- **Results:** exactly the expected orphans are found and nothing still referenced is flagged. Counts, sizes and confidence are correct.
- **Read-only:** a checksum of the analysed globals before and after a scan.

## Delivery (one feature branch and PR per step)

1a. `feature/orphans-counter-history` (done, 0.7.2) and `feature/orphans-counter-retention` (done,
   0.7.3): counter history, on its own so it starts building age data straight away, with its own
   retention.
1b. `feature/orphans-framework` (done, 0.8.0), the backend:
   - **`isc.bytehunter.API`** for both scans, with `Schedule` (daily and weekly) and the orphan task
   - the scan engine, data model, REST and terminal commands
   - the minimum age setting
   - **analyzer A (Interop)**. As built: only a header whose body still exists proves an age (so a
     stray header cannot widen the proof); HL7 and other EDI batches are judged as a family built from
     `ParentId` (`"id:segment"`; `TopParentId` is calculated, not stored); body extents are an explicit
     list of body classes plus every class a header names, since `Ens.StringContainer`,
     `Ens.StreamContainer` and the EDI documents do not extend `Ens.MessageBody`. Bodies are reported
     per concrete class (default storage puts `~Root~Sub~Class~` first in a subclass object's data node),
     with the exact size of their data nodes: on the test server the extent average had given 78 KB per body.
     Test server (2026-10-26, 7 days, 19 s): 129,171 orphans in 23 interop namespaces, 24.1 MB of body data
     (the extent averages had estimated 468.5 MB), mostly `HS.Message.Sync`, `HS.Message.XMLMessage` and
     patient search and fetch requests; spot check of HSREGISTRY body 132 (`HS.Message.PatientSearchRequest`):
     no header at all. The streams of orphaned bodies (`HS.Message.XMLMessage` content) are not counted
     yet: analyzer C.
1c. `feature/orphans-tab` (done, 0.9.0): the Orphans tab. Tiles (orphans, reclaimable, high confidence,
   unproven), space per namespace stacked by confidence (ordinal one-hue blue ramp, validated for light
   and dark), the findings table, and a detail with age proof, notes, first IDs and CSV; run, cancel, delete.
2. `feature/orphans-deleted-classes` (done, 0.10.0): analyzer B. As built:
   - **Candidates:** from the scan's snapshot, globals in non-system databases that no class stores in, in
     any namespace that sees them, leaving out Code, System, Temporary, Logs, Analytics, byte-hunter,
     `^CacheStream` and subscript-mapped globals. Each is checked live in every namespace that sees it.
     A namespace that is gone or cannot be entered makes its globals unjudged.
   - **Registry:** checked 2026-10-27, deleting a class (`$system.OBJ.Delete`) keeps both its data and its
     `%ExtentMgr.GlobalRegistry` rows (`UsedBy` = `Pkg.Cls.cls`, stored in `^rINDEXEXT`). Long names are
     hashed (`^BHProbe.Ve7B89.AndAnEvenLo475ED`), so the registry is the strong evidence.
   - **Kinds:** `deleted-class` (high from the registry, medium from a default-storage or extent-set name) and
     `old-storage` (low: the class exists, its storage moved). Without the registry, old storage counts only
     D, I and S: on the dev instance `^Ens.Config.SearchTablePropC` holds counters that product code keeps
     next to an existing class.
   - **Name alone is not enough** (test server, 2026-10-27: 6 of 12 findings were product globals such as
     `^HS.IHE.v2MessageID`, `^HS.GWAPI.FetchSDA.API`, plus `^OBJ.SYNC.n` and `^IRIS.HSAA.*`): without the
     registry, product globals are left out and one global of the class must hold data shaped like class
     storage (list rows, index names, stream IDs with chunks). `^OBJ.*` (except `^OBJ.DSTIME`) and `^IRIS.*`
     are categorised System. Left on the test server: a local class in the registry (a `HS.Local` GuidStore class) and
     data of the old `ZPM.Dev.*` classes, from before ZPM became %ZPM and %IPM.
   - **Age:** present, without a class and the same size, in the latest snapshot before the cutoff. One
     global of a class that changed makes all its globals unproven. With 90 days of snapshot retention a
     minimum age of 180 or 365 days cannot be proven.
   - **Size:** allocated now, `%GlobalEdit.GetGlobalSize` fast, exact. One finding per class and database;
     the candidates are the global names.
3. `feature/orphans-global-streams` (done, 0.11.0): analyzer C. As built (checked 2026-10-27):
   - **References through SQL:** a stream column returns the full reference `$lb(id, class, location)` for
     embedded streams (`CLASSNAME=0`, stored as just the ID), `%Stream.Object` and `CLASSNAME=1` properties
     (`Ens.StreamContainer` stores `$lb(id, class, "^CacheStream")`), streams in serial objects (column
     `Prop_Inner`, location the serial class's stream global), file streams (location ""); a list returns
     `$lb($lb(id,,location),...)`, an array is the child table `Table_Prop`. Identifiers must be quoted
     (`Full` is reserved). Each field is read once, at the nearest class with an extent that has it.
     The `%Dictionary` package is skipped: its streams are method implementations, and reading them took
     most of the time (61 s down to 9 s on the dev instance).
   - **Copies:** saving a stream on its own and then assigning it to a `CLASSNAME=0` property copies it into
     the class's stream global; the original stays in `^CacheStream`, unreferenced from the start.
   - **Header bodies** that are streams (`MessageBodyClassName` a stream class) count as references to
     `^CacheStream`. `DISTINCT` returns the SQLUPPER form: use `%EXACT`.
   - **Orphan-body streams:** references from bodies the interop analyzer found orphaned in the same scan
     are kept apart, and reported as `orphan-body-stream` when nothing else refers to the stream.
   - **IDs come from `$sequence`**, which reserves ranges per process: the top node can be ahead of the
     stored IDs, and a process can use a reserved ID later. The counter proof says so; a test saves its
     young streams from a job for that reason.
   - **Counter resets:** `CounterHistory.ProvenBefore` takes a lower value recorded after the cutoff (a
     `%KillExtent`), used by A and C.
   - **Not judged:** a stream global some references could not be read for (failed query, namespace that
     cannot be read); listed in the scan's message, which the Orphans tab and `Report.Orphans` show.
   - The orphan analyzers keep their work data in one process-private global each (`^||bh.o`, `^||bh.s`):
     before, `^||bh.o.raw` and the like were separate globals that `Kill ^||bh.o` did not remove.
   - **Speed:** each field is read where it is introduced; a subclass in the extent of its superclass (default
     storage) is read by ID during one walk of the extent, since `Ens.MessageBody` has no bitmap extent index and
     a query on a subclass table scans the whole extent once per subclass. Properties are read per class (by
     parent key: a fifth of the rows of `%Dictionary.CompiledProperty`), and the same query on the same databases
     is read once. A verbose run (`Report.OrphanScan`) prints the time per analyzer and per namespace.
   - **Test server (2026-10-27, 7 days, interop + global-streams, 400 s):** 37,016 streams in `^HS.Message.XMLMessageS`
     (HSREGISTRY) held only by orphaned `HS.Message.XMLMessage` bodies: 581.7 MB, against 6.3 MB for the bodies'
     own data. 1,521 unreferenced streams, all unproven (counter history from 2026-10-23), most in
     `^Ens.MessageBodyS` (HSACCESS, 845) and `^CacheStream` (HSREPOSITORY, 353). global-streams took 238 s:
     finding the classes about 1 s per namespace once the class definitions are cached (7-20 s for the first),
     the walk of 1.2 million bodies in HSREPOSITORY 58 s, `HS.FHIRMeta.Storage.Rsrc` 4 s in each of 12
     namespaces (its own data in each), checking the streams 46 s (mostly measuring the 582 MB). The interop
     analyzer took 162 s there, against 19 s on 2026-10-26: on a dev namespace with 400,000 bodies the code of
     main and of this branch both take 1.8 s, so it is the server's cache, which each scan's stream pass empties.
   - **Done in 0.15.0:** with a namespace filter, interop and global-streams read the judged namespaces, then
     only the namespaces that resolve one of the body extents or stream globals (with data) they judge to the
     same database (`Analyzer:Seeing`); file-streams reads all others only when a judged folder holds stream
     files. Per global, not per database: on the test server `%ALL` maps globals into the TOOLS database, so every
     namespace shares that database, but not the globals TOOLS judges. The dashboard has an Analyzer choice.
     Test server (2026-11-11): TOOLS 278 s -> 7 s, HSREGISTRY 41 s against 360 s for a full scan, with the same
     HSREGISTRY findings as the full scan (only messages created in between differ).
   - **Possible later:** read the stream fields of large extents straight from storage instead of by ID.
4. `feature/orphans-file-streams` (done, 0.12.0): analyzer D, plus stream folders in the Overview. As built
   (checked 2026-10-28):
   - **One reading of references** for both stream analyzers: `orphans.References`, held by the Scanner, run by
     the first stream analyzer of a scan (on the test server that reading takes about three minutes), in `^||bh.r`.
   - **File references in SQL:** `$lb(name, class, "")` for the namespace's default folder (the stream folder of
     its default globals database: `Config.Databases` StreamLocation, else `<database folder>/stream/`),
     `$lb(name, class, folder)` with a `LOCATION` parameter. The old `%Library.File*Stream` keep folder and name
     in an encoded ID that `$listget` rejects: opened to read `Filename`. A file stream assigned to a
     `%Stream.Object` property is copied as a file while SQL gives the class's stream global as location, so
     files are marked by name: any ID that is not a number. Message headers whose body is a file stream count.
   - **Folders:** the stream folders of non-system databases that are a namespace's default database, and the
     folders of `LOCATION` parameters and references. A folder a namespace writes to that could not be read, or
     whose file references could not all be read, is not judged; any namespace that could not be read at all
     leaves the folders outside databases unjudged.
   - **Kinds:** `unreferenced-file` (medium in a database's folder, high for a folder one class writes to),
     `orphan-body-file`, and `missing-file` (references to files that do not exist).
   - **Age:** the modification time (`%File:FileSet`, ODBC time stamps compared as strings). Size: the files.
   - **Overview:** `DatabaseStat` records the stream folder, its file count and size; a *Stream files* tile and
     column (snapshots from 0.12.0 on), and a column in `Report.Show`.
   - Not looked at: the IRISTEMP stream folder (a system database).
   - **Test server (2026-10-28):** no file streams at all (every stream folder empty), so no findings, as expected;
     reading the references took 180 s. A reference ID with a slash that is not a file path gave an empty
     folder: only absolute folders count.
5. `feature/orphans-dstime` (done, 0.13.0): analyzer E. As built (checked 2026-10-28):
   - **Layout:** `^OBJ.DSTIME(class, version, id) = action` (1 insert, 0 update, 2 delete); the version is 0
     unless the class sets `DSINTERVAL`, and each change rewrites the object's entry (an insert followed by an
     update leaves 0). So entries carry no time: the findings are "not about age", like missing files.
   - **Per database:** the databases every namespace keeps `^OBJ.DSTIME` in (where it resolves, plus subscript
     mapped ones), read through `^|"^^dir"|OBJ.DSTIME`; each class is judged against all namespaces sharing that
     database: deleted (high) or without a cube (medium). `isc.bytehunter.DSTime.Cubes` now reports when the
     cubes of a namespace cannot be read; such a database is not judged.
   - **Size:** the class's share of the entries times the allocated space of `^OBJ.DSTIME` in that database in the
     scan's snapshot (an estimate). Candidate: the class's node, `^OBJ.DSTIME("Pkg.Cls")`.
   - Not reported yet: classes whose cube exists but is never synchronised.
   - **Test server (2026-10-28, 2 s):** 878,588 pending changes in 24 findings, all medium (no cube): 842,168 of
     `HS.IHE.ATNA.Repository.Aggregation` in HSAUDIT (11 MB estimated, shared by 18 namespaces), the rest in the
     namespaces' own databases and in HSANALYTICS (`HSAA.*`) and HSREGISTRY (`HS.Registry.*`). Matches
     `Report.DSTime("HSANALYTICS")`; `HSAA.Report.BatchSummary`, which has a cube, is correctly left out.

Then phase 2, cleanup, as a separate plan: dry run, export first, deletion in batches with journaling,
re-verification just before deleting, product APIs (interop purge with `BodiesToo`), an audit log,
and a separate right for cleaning up.

## To verify during implementation

- The exact format of stream references in SQL, for embedded, `%Stream.Object` and file streams.
- ~~The node layout of global stream chunks~~ (checked 2026-10-21): `^Loc(id) = "chunks,size,compressed"`
  for `%Stream.Global*`, or `^Loc(id) = chunks` with the size in `^Loc(id, 0)` for `%Library.Global*Stream`
  and `%Stream.Gbl*Compress`; chunks in `^Loc(id, n)`. The size is before compression. `isc.bytehunter.Streams`
  reads both layouts.
- ~~Whether interop can be enabled in a test namespace~~ (checked 2026-10-26): `%EnsembleMgr.EnableNamespace` takes
  0.4 s; deleting the namespace leaves `^%SYS("Ensemble","InstalledNamespace",ns)` behind, so tests remove it.
- What `TopParentId` means in edge cases. ~~`%ExtentMgr.GlobalRegistry`~~ (checked 2026-10-27, see step 2).
- ~~Task Manager weekly scheduling fields~~ (checked 2026-10-26): `TimePeriod` 1 = weekly, `TimePeriodDay` 1 = Sunday
  to 7 = Saturday.

## Performance

Marking reads only reference columns, never stream data. Sweeping costs one `$order` and one index lookup per ID.
That is roughly minutes for tens of millions of objects, which is acceptable for an on-demand or scheduled
background job with progress and cancel.
