# byte-hunter

Disk usage analysis for InterSystems IRIS and the products built on it: IRIS for
Health, Health Connect and HealthShare. byte-hunter shows
which databases, namespaces, globals and classes take up space, and how that
changes over time.

- **Per database:** file size, free space inside the file, and space allocated to globals.
- **Per namespace:** every database the namespace uses (globals, routines and mapped
  databases) and the globals it sees through its mappings, including subscript level mappings.
- **Per global:** the class that stores data in it, and a category (Application,
  Interoperability, HealthShare, Code, Logs, Temporary, System, Byte Hunter or Unattributed).
- **Snapshots:** each scan is saved, so you can compare two scans to see which
  globals grew or shrank.
- **Per class over time:** size, number of objects and bytes per object of each
  persistent class, and which classes grow fastest.
- A **terminal report**, a **REST API** and a **web dashboard**, all ObjectScript
  with no Python needed. Charts use [Apache ECharts](https://echarts.apache.org/),
  which ships with the package so the dashboard works offline.

- An **orphan scan** (read-only) that finds data nothing refers to any more: so far
  interoperability message bodies without a header, the globals of deleted classes, global and
  file streams nothing refers to, and IRIS BI changes nothing will process, from the dashboard, the
  terminal, the REST API and code. See [Orphan scan](#orphan-scan).

Planned: cleaning up.

## Install

byte-hunter needs IRIS 2022.1 or later, or IRIS for Health, Health Connect or HealthShare on
IRIS 2022.1 or later, and IPM 0.9.0 or later
(check with `zpm "version"`).

byte-hunter keeps its snapshots in the namespace it is installed in. Every snapshot
adds a row for each global in each namespace, so on a big instance this can grow to
hundreds of MB over the retention period. To keep that out of the data it analyses,
install it in its own namespace with its own database (recommended):

```
%SYS>set dir=##class(%File).NormalizeDirectory("bytehunter",$system.Util.ManagerDirectory()) do ##class(%File).CreateDirectoryChain(dir)
%SYS>do ##class(Security.Resources).Create("%DB_BYTEHUNTER","byte-hunter database","","") do ##class(Security.Roles).Create("%DB_BYTEHUNTER","byte-hunter database","%DB_BYTEHUNTER:RW")
%SYS>do ##class(SYS.Database).CreateDatabase(dir,,,,"%DB_BYTEHUNTER")
%SYS>kill p set p("Directory")=dir,p("Resource")="%DB_BYTEHUNTER" do ##class(Config.Databases).Create("BYTEHUNTER",.p)
%SYS>kill p set p("Globals")="BYTEHUNTER",p("Routines")="BYTEHUNTER" do ##class(Config.Namespaces).Create("BYTEHUNTER",.p)
%SYS>zn "BYTEHUNTER"
BYTEHUNTER>zpm "install byte-hunter"
```

If `zpm` is not available in the new namespace, map IPM to it with `zpm "enable -map -globally"`
in `%SYS` first.

> **Not in the IPM registry yet.** We are starting the process of making byte-hunter available
> through [Open Exchange](https://openexchange.intersystems.com) and its IPM registry; until then
> `zpm "install byte-hunter"` does not find it. Load it from a clone of this repository instead
> (`zpm "load /path/to/byte-hunter -v"`), or from a `.tgz` package as in
> [docs/production-install.md](docs/production-install.md).

You can also create the namespace in the Management Portal (System Administration ›
Configuration › System Configuration › Namespaces), with a new database for it.

It works in any namespace. Wherever it is installed, its own globals are listed in the
**Byte Hunter** category, so you can tell them apart from your data. The BYTEHUNTER
database shows how much space byte-hunter itself takes.

Installing at a customer site, behind a web server such as IIS, with LDAP or without
internet access, needs a few extra steps: see
[docs/production-install.md](docs/production-install.md).

### Docker (development)

The Docker build creates the BYTEHUNTER namespace and installs byte-hunter there.

```
$ docker compose up -d --build
```

This builds IRIS for Health, which the tests need (plain IRIS has no HL7 or DICOM classes). To use plain IRIS
instead, switch the commented `IMAGE` line in `docker-compose.yml` and build again; a new build starts with a fresh
instance.

To reload the source after a change, copy it into the container and load it there:

```
$ docker compose exec -u root iris sh -c 'rm -rf /tmp/bh-dev && mkdir /tmp/bh-dev'
$ for p in src web tests module.xml; do docker compose cp $p iris:/tmp/bh-dev/; done
$ docker compose exec -u root iris chown -R irisowner /tmp/bh-dev
$ docker compose exec iris iris session iris -U BYTEHUNTER
BYTEHUNTER>zpm "load /tmp/bh-dev -v"
```

The compose file has a bind mount of the project folder commented out. It is simpler, but
Docker Desktop's file sharing on macOS stopped responding with it and blocked the container.

## Terminal

```
BYTEHUNTER>do ##class(isc.bytehunter.Report).Scan()            // take a snapshot (fast mode) and show the summary
BYTEHUNTER>do ##class(isc.bytehunter.Report).Show()            // instance summary of the latest snapshot
BYTEHUNTER>do ##class(isc.bytehunter.Report).Show("USER")      // one namespace: databases, categories, largest globals
BYTEHUNTER>do ##class(isc.bytehunter.Report).Show("USER",,1)   // include system databases (IRISLIB, IRISSYS, ...)
BYTEHUNTER>do ##class(isc.bytehunter.Report).Show("USER",,,, "Interop,HS")  // without Interoperability and HealthShare data
BYTEHUNTER>do ##class(isc.bytehunter.Report).Top("USER", 50)   // the 50 largest globals
BYTEHUNTER>do ##class(isc.bytehunter.Report).Compare()         // growth between the last two snapshots
BYTEHUNTER>do ##class(isc.bytehunter.Report).Classes("USER", 30)  // classes that grew most in the last 30 days
BYTEHUNTER>do ##class(isc.bytehunter.Report).ClassHistory("USER", "MyApp.Order")
BYTEHUNTER>do ##class(isc.bytehunter.Report).List()            // all snapshots
BYTEHUNTER>do ##class(isc.bytehunter.Report).DSTime("USER")     // pending IRIS BI changes in ^OBJ.DSTIME, per class
BYTEHUNTER>do ##class(isc.bytehunter.Report).Streams("USER")    // streams in ^CacheStream and the classes that can store them
BYTEHUNTER>do ##class(isc.bytehunter.Report).OrphanScan()        // orphan scan (read-only), then its findings
BYTEHUNTER>do ##class(isc.bytehunter.Report).Orphans()           // findings of the latest orphan scan
BYTEHUNTER>do ##class(isc.bytehunter.Report).OrphanFinding(12)   // one finding: age proof, notes, first IDs
BYTEHUNTER>do ##class(isc.bytehunter.Report).OrphanScans()       // all orphan scans
```

`Scan("exact")` takes an exact snapshot (see [Scan modes](#scan-modes)).
`Show`, `Top`, `Compare` and `Classes` take a last argument `hide`: categories to leave
out, comma separated (`"Interop"` and `"HS"` are short for Interoperability and HealthShare).

## Web dashboard

Open `http://<host>:<port>/byte-hunter/` and log in with an IRIS account that
has the `%Admin_Manage` privilege. The dashboard has six views:

- **Overview:** totals, used and free space per database, and space per namespace. *Stream files*
  is the size of the databases' stream folders, where file streams are kept: disk space outside the
  database files.
- **Namespace:** a treemap (database › category › global) and the largest globals and classes
  (20 at a time, sorting by a column sorts all of them).
- **Classes:** class growth between two snapshots (the two latest by default), with
  a size trend per class over the snapshots in between. Click a class to see its
  size, object count and bytes per object over time.
- **Growth:** what changed between two snapshots (the two latest by default).
- **Orphans:** run an [orphan scan](#orphan-scan) (read-only) for data older than a week, a month,
  half a year or a year, in all namespaces or one, with all analyzers or one, and see its results: the orphans, their space,
  how much of it is high confidence, the space per namespace by confidence, and the findings. Click a
  finding for how its age was proven, notes, the first IDs (or globals, or stream IDs) and a CSV of all of them.
  *Show* lists all findings, only the deleted ones (struck through until the next scan), or only the others.
- **Snapshots:** every scan, including failed ones. Tick snapshots, or all of them with the box
  in the header, and delete them. A scan that is still running cannot be deleted. *Snapshot size*
  is the space the snapshot itself takes (see [Snapshot size](#snapshot-size)); the Databases,
  Namespaces and Instance columns describe the instance when the scan ran.

A chart or table that takes longer than about 2 seconds shows *Loading...* until it is drawn.

Click the icon at the top left for *About*: the version, what the numbers do and do not promise,
and the license. *Help* at the top right explains each tab and the terms in short, opening at the
tab you are on.

The filters at the top apply to every view:

- **Show system databases** and **Show system namespaces** add IRISLIB, IRISSYS, HSLIB,
  ... and namespaces such as %SYS and HSLIB. The system databases are the ones installed with the
  product: IRISSYS, IRISLIB, IRISTEMP, IRISAUDIT, IRISLOCALDATA, IRISSECURITY, IRISMETRICS, ENSLIB,
  and for HealthShare HSLIB, HSSYS, HSSYSLOCALTEMP, HSAALIB and HSPILIB.
- **Hide Interop** and **Hide HealthShare** leave out the Interoperability and HealthShare
  categories (message headers, HL7 messages, event logs, ^HS.* globals, ...). On a
  HealthShare installation these are often most of the space, and they can hide the
  application data you are looking for. Filtered views are labelled *excluding ...*.
  *Hide HealthShare* only shows on IRIS for Health and HealthShare.
  Database file sizes and free space are physical and never filtered.

## REST API

The API is at `/api/byte-hunter`. Every call needs password authentication and the
`%Admin_Manage:USE` privilege. Sizes are in MB.

| Method | Path | |
|---|---|---|
| GET | `/snapshots` | all snapshots |
| POST | `/snapshots` | start a scan in the background, body `{"mode": "fast"}` or `{"mode": "exact"}` |
| GET | `/snapshots/latest` | latest completed snapshot |
| GET | `/snapshots/sizes` | space byte-hunter's tables take, and an estimate per snapshot |
| GET | `/snapshots/:id` | status and progress of a snapshot |
| DELETE | `/snapshots/:id` | delete a snapshot |
| GET | `/snapshots/:id/databases` | database statistics |
| GET | `/snapshots/:id/namespaces` | totals per namespace |
| GET | `/snapshots/:id/namespaces/:ns` | databases, categories, classes and largest globals of a namespace (`?top=`, `0` = all) |
| GET | `/snapshots/:id/namespaces/:ns/tree` | namespace › database › category › global hierarchy |
| GET | `/compare?from=:id&to=:id` | growth per database and global |
| GET | `/snapshots/:id/namespaces/:ns/classes` | class growth up to snapshot `:id` (`?days=30`, `0` = all, or `?from=:id`; `&top=`) |
| GET | `/namespaces/:ns/classes/history?class=` | size and object count of one class in every snapshot |
| GET | `/namespaces/:ns/dstime` | pending IRIS BI changes in `^OBJ.DSTIME` per class, with their cubes (live, not from a snapshot) |
| GET | `/namespaces/:ns/streams` | number and size of the streams in `^CacheStream`, the largest ones, and the classes that can store streams there (live) |
| GET | `/orphans/scans` | all orphan scans |
| POST | `/orphans/scans` | start an orphan scan in the background, body `{"minAgeDays": 31, "namespaces": ["USER"]}` (both optional) |
| GET | `/orphans/scans/:id` | an orphan scan with its totals and findings (`?namespace=`) |
| DELETE | `/orphans/scans/:id` | delete an orphan scan |
| POST | `/orphans/scans/:id/cancel` | stop a running orphan scan |
| GET | `/orphans/scans/:id/findings` | the findings of an orphan scan (`?namespace=`) |
| GET | `/orphans/findings/:id/candidates` | the IDs (or globals, or stream IDs) of a finding (`?max=`, default 1000, `0` = all), or all as CSV with `?format=csv` |
| POST | `/orphans/findings/:id/delete` | delete the orphans of a finding in the background, body `{"confirm": "yes"}`, or `{"checkOnly": true}` to only check; `"export": false` skips the exports. See [Deleting orphans](#deleting-orphans-byte-killer) |
| GET | `/orphans/deletions/:id` | a deletion with its progress and result |
| POST | `/cleanup` | switch Byte Killer on (`{"enabled": true, "confirm": "yes"}`) or off (`{"enabled": false}`); needs `ByteHunter_Cleanup:USE` |
| POST | `/orphans/deletions/:id/cancel` | stop a running deletion |
| GET | `/status` | whether a scan is running, the installed `version`, whether this is IRIS for Health or HealthShare (`healthcare`), and whether deleting is switched on (`cleanupEnabled`), allowed for this user (`canDelete`), and whether this user may switch it (`cleanupRight`) |

By default system databases are left out. Add `includeSystem=1` to include them.
Add `hideInterop=1` and/or `hideHealthShare=1` to leave out those categories; database file
sizes and free space are not affected. `/namespaces` then also returns how much was left out
per namespace (`hiddenGlobalCount`, `hiddenMB`).

```
$ curl -u _SYSTEM http://localhost:52773/api/byte-hunter/snapshots/latest
```

## Scan modes

- **fast** (default) gives the allocated size of each global without reading
  every data block, so it is much quicker than exact mode.
- **exact** reads every block and also gives the space each global actually uses
  (allocated minus free space in its blocks). This takes much longer on large databases.

Only one scan runs at a time.

## Scheduling and retention

```
BYTEHUNTER>do ##class(isc.bytehunter.Task).Schedule("02:00", "fast")    // daily task in the current namespace
BYTEHUNTER>do ##class(isc.bytehunter.Config).Set("RetentionDays", 30)  // the task removes older snapshots
BYTEHUNTER>do ##class(isc.bytehunter.Config).Show()
```

You can also add the task by hand in the Management Portal: System Operation ›
Task Manager › New Task, then choose task type *Byte Hunter disk usage scan*.

For weekly tasks, and for the orphan scan, use `isc.bytehunter.API.Schedule` (see [Code](#code)).

Every scan also records the ID and stream counters of the classes in non-system databases, when
they are new or have changed since the last scan. The orphan scan uses this counter history to
prove how old unreferenced data is, so it is worth scheduling the daily task: the history only
starts with the first scan. It is kept apart from the snapshots, deleting a snapshot keeps it,
and the daily task removes history older than `CounterRetentionDays` (400 by default, so data
older than a year can be proven):

```
BYTEHUNTER>do ##class(isc.bytehunter.Config).Set("CounterRetentionDays", 400)
```

### Snapshot size

The Snapshots tab shows how much space all snapshots take together, and an estimate per snapshot:
each table's space (measured when you open the tab) shared out by the snapshot's rows. Deleting a
snapshot frees that space inside the database; the database file does not shrink.

Every namespace sees the system databases (IRISLIB, IRISSYS, HSLIB, ...). Since 0.5.0 a snapshot
stores their globals once for each distinct way namespaces see them, not once per namespace; the
views and reports are the same. On a test instance with 27 namespaces this made a snapshot 23%
smaller (372 KB to 287 KB), and the more namespaces an instance has, the more it saves. Snapshots
taken before 0.5.0 keep their layout. To store system databases per namespace again:

```
BYTEHUNTER>do ##class(isc.bytehunter.Config).Set("ShareSystemDatabases", 0)
```

## Categories

Each global is categorised by the class that owns it, or by its name when no
class owns it. Globals that no class owns and that match no rule are
**Unattributed**. These are the first place to look for data nobody uses any more.
Interop message bodies of your own classes (for example `MyApp.Request`) are
**Application** data, not Interoperability.

`^CacheStream` is where IRIS keeps standalone global streams (`%Stream.GlobalCharacter`,
`%Stream.GlobalBinary`) by default, for many classes at once. byte-hunter doesn't charge it to one
class but shows it as *shared stream storage*, in the Unattributed category. Streams left behind
by deleted objects often end up here.

To see what is in it, use *Count streams* on the Namespace tab (or `Report.Streams`). It counts the
streams and their size before compression, lists the largest, and lists the classes that can store
streams there: persistent and serial classes with a `%Stream.Object` property (such as
`Ens.StreamContainer` and the HTTP, REST and SOAP generic messages), and classes whose storage names
`^CacheStream` as their stream location. It reads only the header of each stream, not its data, so it is quick
even for millions of streams, and stops after 20 seconds. Which of them nothing refers to any more,
the [orphan scan](#orphan-scan) finds.

You can add your own rules (longest prefix wins):

```
BYTEHUNTER>do ##class(isc.bytehunter.Categorizer).AddRule("MyApp.Log", "Logs")
```

### IRIS BI change log (`^OBJ.DSTIME`)

Classes with `DSTIME = "AUTO"` record every insert, update and delete in `^OBJ.DSTIME`
until a cube based on the class is built or synchronised. When no cube uses the class, or
its cube is never synchronised, the global only grows. byte-hunter puts it in the
**Analytics** category. On the Namespace tab, *Count pending changes* lists the pending
changes per class, with the cubes based on each class in every namespace that shares the
global, and flags classes without a cube and classes that no longer exist. Counting reads
the live global and stops after 20 seconds on very large ones. The [orphan scan](#orphan-scan)
reports those classes as findings.

## Classes and objects

Every snapshot stores, per namespace, the size of each persistent class (the
globals it stores data in) and its number of objects. Growth needs history, so
schedule the daily task. byte-hunter counts objects in one of two ways:

- **Exact:** for classes with a bitmap extent index (any class with a bitmap index
  has one), byte-hunter counts the bits in it. That is cheap, even for big tables.
- **IDs issued:** for other classes, byte-hunter uses the last ID handed out by the
  ID counter. Deleted objects are still counted, so this is an upper bound. Bytes
  per object is not shown for these classes.

Classes with a custom IdKey and no bitmap extent get no object count.

## Orphan scan

The orphan scan looks for data that nothing refers to any more. It is **read-only**: it never
changes or deletes anything in the databases it looks at, so it is safe to run on production.
Cleaning up is not part of byte-hunter yet.

It only counts data as an orphan when it can prove the data is older than a minimum age: a week,
a month (the default), half a year or a year. A body saved a second ago may simply not have its
header yet. Data whose age it cannot prove is reported as *unproven* and not counted.

```
BYTEHUNTER>do ##class(isc.bytehunter.Report).OrphanScan()       // older than the OrphanMinAgeDays setting (31)
BYTEHUNTER>do ##class(isc.bytehunter.Report).OrphanScan(180)    // older than half a year
BYTEHUNTER>do ##class(isc.bytehunter.Config).Set("OrphanMinAgeDays", 7)   // 7, 31, 180 or 365
```

What it finds so far. The **interop** analyzer, in every namespace with interoperability enabled:

- **body-without-header:** message bodies no message header points to. Purging messages without
  *Include message bodies* (`BodiesToo = 0`, the default of the purge task and of
  `Ens.MessageHeader.Purge`) leaves the bodies behind. It looks at the extents of the message body
  classes (`Ens.MessageBody` and its subclasses, `Ens.StringContainer`, `Ens.StreamContainer`, HL7,
  X12, XML, EDIFACT, ASTM and DICOM documents) and of every class a header names. A batch document
  (an HL7 file or batch) counts as referenced when any document of its batch is.
- **header-without-body:** headers whose body no longer exists. Little space, but the message viewer
  cannot show them.
- **process-without-session:** business process instances whose session has no message headers left.

How it proves age: a body ID is old enough when it is at or below the highest body ID of a header
created before the cutoff, or at or below its class's ID counter on the cutoff date (from the counter
history every snapshot records). IDs only go up, so a lower ID existed earlier.

Bodies are reported per class (an `Ens.MessageBody` extent splits into `HS.Message.PatientSearchRequest`,
`Ens.StringRequest`, ...). Each finding has a **confidence**: *high* for the message body classes,
*medium* for classes a header names that may also hold other data, and for business processes. The
size of bodies is exact for their own data in the data global, without their index entries and the
streams they point to; for headers and business processes it is an estimate, the number of orphans
times the bytes per object of the class in the latest snapshot.

Known limits: a body held only by a business process context, without a header, also counts (the
minimum age rules out almost all of these); streams a body points to are not counted yet.

The **deleted-classes** analyzer looks for globals a class used to store its data in. Deleting a class
keeps its data unless its extent is deleted too, and changing a class's storage leaves the old globals
behind. It takes the globals no class stores in from the latest snapshot (in databases that are not
system databases, and in every namespace that sees them), then checks each one live:

- **deleted-class:** the class no longer exists in any namespace that sees the global. *High*
  confidence when the extent registry (`%ExtentMgr.GlobalRegistry`) still lists the global as storage
  of the class; *medium* when only the name looks like class storage: `^Pkg.ClsD`, `I`, `S` or `C`
  (default storage), or an extent set such as `^CIH1.BYPB.1`.
- **old-storage:** the class still exists but its storage uses other globals now. *Low* confidence.
  Without a registry entry only `^Pkg.ClsD`, `I` and `S` count: code often keeps counters of its own
  in `^Pkg.ClsC`.

Without a registry entry the name alone is not enough. Product globals (`^Ens.*`, `^HS.*`) are left
out, because many have such names without being class storage (`^HS.IHE.v2MessageID`), and one global
of the class must hold data shaped like class storage: rows that are lists in the data global, index
names in the index global, or stream IDs with chunks in the stream global.

A finding groups the globals of one class in one database, sized by the space allocated to them now.
Age comes from the snapshot history: a global counts when it was already there, without a class and
with the same size, in the latest snapshot taken before the cutoff. When one global of a class has
changed since then, something still writes to it, and none of its globals counts. Snapshots are kept
90 days by default (`RetentionDays`), so a minimum age of half a year or a year needs a longer retention.

The **global-streams** analyzer looks for global streams nothing refers to. It reads every stream
property of every class with an extent, in every namespace, through SQL, which returns each reference in
full (ID, class and stream global): embedded streams, `%Stream.Object` properties, streams in serial
objects, lists and arrays of streams. Message headers whose body is a stream count as references too.
Then it walks the streams in each stream global: the classes' stream locations and `^CacheStream`.

- **unreferenced-stream:** streams no object in any namespace that sees the global refers to. *High*
  confidence for the stream global of one class (extent); *medium* for `^CacheStream`, which holds the
  standalone streams of all classes, and globals several classes use. A common source: a stream saved on
  its own and then assigned to a stream property is copied into the class's stream global, and the
  original stays behind in `^CacheStream`.
- **orphan-body-stream:** streams only message bodies refer to that the interop analyzer found orphaned
  in the same scan. They are not part of the bodies' own size, and go when the bodies are deleted with
  their streams.

Age comes from the counter history: a stream ID at or below its global's counter on the cutoff date
was handed out before then. Stream IDs come from `$sequence`, which reserves a few IDs per process, so a
stream saved later by a process that had reserved its ID before the cutoff counts as old too. The
counter history starts with byte-hunter 0.7.3, so streams can only be proven old a minimum age after
the first snapshot with it. Sizes are the stored length of the stream's nodes (streams are stored
compressed). A stream global some references could not be read for is not judged; the scan's message
lists them.

The **file-streams** analyzer does the same for file streams, from the same reading of references (it
is read once per scan, for both). It looks at the stream folder of every database that is a namespace's
default database (the database's *Stream location*, by default the `stream` folder next to its
`IRIS.DAT`), and at the folders of `LOCATION` parameters and references.

- **unreferenced-file:** stream files (`*.stream`) nothing refers to. *Medium* confidence in a database's
  stream folder, where the file streams of all its namespaces' classes go, and file streams saved on their
  own; *high* for a folder only one class writes to.
- **orphan-body-file:** files only orphaned message bodies refer to.
- **missing-file:** objects that refer to a stream file that does not exist: those streams are broken.

A file is referenced when any reference has its name, whatever folder it is in: a file stream assigned to
a `%Stream.Object` property is copied, and SQL then gives the class's stream global as its location. Age
comes from the file's modification time, size from the file itself. File streams are space on disk next to
the database files, so the Overview shows the stream folders as *Stream files*.

Without a namespace filter the interop and stream analyzers read every namespace. On a HealthShare test
server with 23 namespaces that takes about four minutes. Limited to some namespaces, they read those first,
then only the namespaces that resolve one of the message body globals or stream globals they judge to the
same database: a reference holds a global name, which resolves in the namespace of the reference, so no
other namespace can point there. `Report.OrphanScan` lists them (*Also reading ...*). File streams reads
the other namespaces too, but only when a folder of the judged namespaces holds stream files, since any
namespace can refer to a file by its path.
`Report.OrphanScan` shows the time per analyzer and per namespace:

```
BYTEHUNTER>do ##class(isc.bytehunter.Report).OrphanScan(7, "", "interop,global-streams,file-streams")
```

The **dicom-data** analyzer (since 0.25.0) looks at `^EnsDICOM.Data`, where DICOM data objects (a document's
CommandSet and MutableDataSet) keep their data:

- **dicom-data-without-document:** keys that no DICOM document, nor any other stored object, refers to. DICOM
  documents built in memory and never saved leave them behind; at a customer one namespace had 18,144 of them.
  Judged per database, with the references of every interop namespace that keeps `^EnsDICOM.Data` there.

Age: the key is at or below the `^EnsDICOM.Data` counter's value at the cutoff. The sizing scan records that counter
in the counter history, so the proof works once the history reaches back a minimum age.

The **dstime** analyzer looks at the IRIS BI change log, `^OBJ.DSTIME` (see
[IRIS BI change log](#iris-bi-change-log-objdstime)). It counts the pending changes per class in each
database itself, not through one namespace, since a subscript mapping can split the global over
databases, and judges each class against every namespace that keeps `^OBJ.DSTIME` in that database:

- **dstime-deleted-class:** the class no longer exists in any of them. *High* confidence.
- **dstime-no-cube:** no cube in any of them is based on the class. *Medium*: a cube can still be added.

Nothing processes these entries, however old they are, so the minimum age does not apply; each change
to an object rewrites its entry, so entries carry no time anyway. The size is an estimate: the class's
share of the entries times the space `^OBJ.DSTIME` has in that database in the latest snapshot. A
database is not judged when the cubes of a namespace that shares it could not be read.

## Deleting orphans (Byte Killer)

byte-hunter only reads, unless deleting is switched on. Then the dashboard becomes **Byte Killer**,
with its own name, icon and red accents, so it is clear at a glance that it can delete. Switch it off
again and it is the read-only Byte Hunter.

Deleting, and switching it on or off, needs the **`ByteHunter_Cleanup:USE`** privilege, on top of
`%Admin_Manage:USE`. The package creates the resource but gives it to no role: add it to a role of the
people who may delete (Management Portal › System Administration › Security › Roles).

Users with that privilege have a **Byte Killer…** button in the top bar. It opens *Welcome to the danger
zone!*, which warns that data can be lost; type `yes` to switch Byte Killer on. *Back to Byte Hunter*
switches it off again. Deleting is switched on for the whole instance (the `CleanupEnabled` setting), and
both directions are written to the IRIS audit log (`ByteHunter/Cleanup/Switch`). The dashboard itself
always starts as read-only Byte Hunter: after a login, in a new browser tab and after *Log out*, also
while deleting is still on. Byte Killer is there only in the tab where the danger zone was passed. From the
terminal:

```
BYTEHUNTER>write ##class(isc.bytehunter.API).SwitchCleanup(1, {"confirm": "yes"})   // on
BYTEHUNTER>write ##class(isc.bytehunter.API).SwitchCleanup(0)                       // off
```

What can be deleted, so far:

- **Globals of deleted classes** (*deleted-class*): the whole globals.
- **DICOM data without a document** (*dicom-data-without-document*): the key's node in `^EnsDICOM.Data`,
  checked again first against the references of every namespace that keeps it there.
- **IRIS BI changes nothing will process** (*dstime-deleted-class*, *dstime-no-cube*): the class's node in
  `^OBJ.DSTIME`.
- **Message bodies without a header** (*body-without-header*): deleted as the interoperability purge does,
  with `%DeleteId` (which deletes the streams the body holds) and their search table entries. A body that
  holds a file stream goes with a copy of the file in its export (since 0.21.0), and the restore puts the file
  back where the stream points. Not classes with `ENSPURGE = 0`.
- **DICOM documents** without a header, since 0.24.0: exported with their FixedDataSet and its file, the PixelData
  file, and the data of their CommandSet and MutableDataSet (`^EnsDICOM.Data`). A shallow clone shares all of that with
  its original; a document that shares its data with one that is not an orphan of the same finding stays, with the
  reason, since deleting it would break the other.
- **HL7 and EDI documents** (X12, EDIFACT, ASTM, XML) without a header, since 0.20.0: exported with their
  segments (EDI XML: its stored XML DOM). Segments can be shared between documents: a restore puts a segment
  back when it is gone, and otherwise adds the document to its users again. Deleting a document also deletes
  its batch and its copies (as `%OnDelete` does); when one of those is not an orphan of the same finding, the
  document stays, with the reason.
- **Headers without a body** (*header-without-body*) and **business processes without a session**
  (*process-without-session*; a BPL process goes with its context and threads).
- **Global streams nothing refers to** (*unreferenced-stream*, also in `^CacheStream`): the stream's node.
  Streams only orphaned message bodies hold (*orphan-body-stream*) are not deleted on their own: they go
  with the bodies.
- **Stream files nothing refers to** (*unreferenced-file*): the file. Files only orphaned bodies hold
  (*orphan-body-file*) go with their bodies, not on their own, and a missing file (*missing-file*) is nothing
  to delete.

Only high and medium confidence findings, and only their proven orphans: the unproven ones are never
touched (see [docs/cleanup-plan.md](docs/cleanup-plan.md)).

On the Orphans tab, click a finding, then *Delete orphans…*. The dialog shows what will go. *Check only*
checks every orphan again without deleting anything; to delete, type `yes` and click *Delete*. It runs in
the background with progress and can be cancelled; what was deleted until then stays deleted.

- **Checked again.** Just before each orphan goes, the scan's own test runs again: a global of a deleted
  class must still have the size the scan measured (when one global of the class changed, none goes), no
  class may store in it now, and the class must not have come back; for IRIS BI changes, no cube may be
  based on the class now; a message body must still exist and no header may point to it now (in every
  namespace that sees its extent), a header must still miss its body, and a process's session must still
  have no headers; for global streams, the references to the stream's global are read again once per
  deletion, in every namespace that sees it (references from orphaned bodies count too), and a stream must
  still have the size the scan measured; for stream files the references of every namespace are read
  again (any namespace can refer to a file by its path), and a file must still have its size and still be
  last changed before the cutoff. Orphans that no longer pass are skipped, with the reason.
- **Exported first,** unless you untick it: each global (or `^OBJ.DSTIME` node) is written to a `.gof` file
  in the `CleanupExportFolder` setting's folder (by default `exports` next to byte-hunter's database);
  interoperability objects and streams go 1,000 (or about 100 MB) to a file, an object with its own nodes
  and the global streams it holds. Exports are staged in IRISTEMP, so they grow neither byte-hunter's
  database nor the journal. Stream files are copied into a folder per batch instead; an interoperability
  export is a folder too (since 0.21.0): `nodes.gof` and `files/`, the copies of the bodies' stream files.
  `write ##class(isc.bytehunter.API).RestoreDeletion(<id>)` puts it back, with the same IDs, and rebuilds
  the indexes of the objects it puts back; search table entries are not put back. Once everything is
  back the deletion is marked *restored*, written to the audit log, and its finding can be checked and
  deleted again. Restoring needs `ByteHunter_Cleanup:USE` too.
- **Room for the exports.** The delete dialog shows the export folder, the free space on its disk and what
  the exports take so far; *Change…* sets the folder (a full path byte-hunter can write to; empty for the
  default), which needs `ByteHunter_Cleanup:USE` and is written to the audit log. A deletion keeps
  `CleanupExportMinFreeMB` free on that disk (1024 by default): it does not start when the finding's size
  and that reserve do not fit, and it stops after an export file that leaves less, without deleting that
  batch. A message body's size does not include its streams, so leave room for those.
- **Exports are kept** until you delete them: `do ##class(isc.bytehunter.Report).DeleteExports(<id>)` (asks to
  type yes), or *Delete exports…* in the finding's detail. Or set `CleanupExportRetentionDays` (0 by default:
  kept) and the daily task deletes older ones. A deletion whose exports are gone can no longer be put back.
- **Recorded.** Every deletion is kept with who, when, what, how much and the size of its exports, also after
  its orphan scan is purged (`DeletionRetentionDays`, 0 by default: kept; purging a record deletes its exports
  too), and written to the IRIS audit log as the `ByteHunter/Cleanup/Delete` event when auditing is on.
  `Report.Deletions()` lists them with the size of their exports, and the total.
- **Marked deleted** on the Orphans tab until the next orphan scan, which no longer finds what was deleted. Also
  in another scan's list when a later deletion of the same namespace, kind and target removed its orphans, and
  for the streams and files only orphaned bodies held, once those bodies are deleted (since 0.22.0).

In the terminal:

```
BYTEHUNTER>do ##class(isc.bytehunter.Report).DeleteOrphans(<finding>)      // shows the finding, asks to type yes
BYTEHUNTER>do ##class(isc.bytehunter.Report).DeleteOrphans(<finding>, 1)   // check only
BYTEHUNTER>do ##class(isc.bytehunter.Report).Deletions()                   // all deletions and checks, with their IDs
BYTEHUNTER>do ##class(isc.bytehunter.Report).Deletion(<deletion>)          // what a deletion did
```

The finding's detail on the Orphans tab also shows the deletion's ID and the restore command.

From code: `##class(isc.bytehunter.API).DeleteOrphans(.deletionId, findingId, {"confirm": "yes"})`.

## Code

`isc.bytehunter.API` is the supported entry point for code; other classes can change between versions.

```objectscript
// sizing scan: wait 1 (default) runs in this process, wait 0 in a background job
set sc = ##class(isc.bytehunter.API).Scan(.snapshotId, {"mode": "fast", "wait": 1})
set snapshot = ##class(isc.bytehunter.API).GetSnapshot(snapshotId)

// orphan scan, then its totals and findings
set sc = ##class(isc.bytehunter.API).OrphanScan(.scanId, {"minAgeDays": 31, "namespaces": ["USER"], "wait": 1})
set result = ##class(isc.bytehunter.API).GetOrphanScan(scanId)
set ids = ##class(isc.bytehunter.API).GetCandidates(result.findings.%Get(0).id, 100)

write ##class(isc.bytehunter.API).IsRunning("scan"), ##class(isc.bytehunter.API).IsRunning("orphans")
write ##class(isc.bytehunter.API).Version(), ##class(isc.bytehunter.API).IsHealthcare()   // installed version, IRIS for Health, Health Connect or HealthShare

// Task Manager tasks in the current namespace, daily or weekly
set sc = ##class(isc.bytehunter.API).Schedule("scan", {"frequency": "daily", "time": "02:00", "mode": "fast"}, .taskId)
set sc = ##class(isc.bytehunter.API).Schedule("orphans", {"frequency": "weekly", "day": "sunday", "time": "03:00", "minAgeDays": 31}, .taskId)
```

In the Management Portal, add a task of type *Byte Hunter orphan scan* in the namespace byte-hunter is
installed in. *MinAgeDays* is a week, a month, half a year or a year; *Analyzers* is a comma separated
list of `interop`, `deleted-classes`, `global-streams`, `file-streams`, `dstime` and `dicom-data` (empty for all);
*Namespaces* the namespaces to judge, comma separated (empty for all); *RetentionDays* how long to keep
orphan scans (empty for the `OrphanRetentionDays` setting, 0 for ever).

Only one sizing scan and one orphan scan run at a time; a second one returns an error. The daily
scan task and the orphan task (*Byte Hunter orphan scan* in the Task Manager) both delete orphan
scans older than `OrphanRetentionDays` (90 by default), also the ones run by hand. An orphan scan
takes about 1.4 MB on a HealthShare test server with 129,000 orphans, mostly its list of IDs; delete
one by hand with *Delete scan* on the Orphans tab.

## How to read the numbers

- A database shared by several namespaces counts in each of those namespaces. Instance
  totals (Overview tiles) count every database file once.
- **Free inside files** is space IRIS can reuse, but the file doesn't shrink
  on its own. Use compact and truncate (`^DATABASE`) to give it back to the file system.
- Subscript level mapped globals are listed once for each database they live in,
  marked *subscript mapped*.

## Privileges

To scan, you need access to the `%SYS` namespace (Config and SYS.Database classes)
and read access to the databases you want to see. If byte-hunter can't read a database,
it records the error for that database and scans the rest.

- `%All` sees everything.
- `%Manager` sees everything except IRISSECURITY and IRISMETRICS, which show up
  with a `<PROTECT>` error.

byte-hunter's own tables need no SQL privileges. Access is controlled by
`%Admin_Manage:USE` (REST API) and by who can run code in the namespace (terminal).

## Tests

```
BYTEHUNTER>zpm "byte-hunter test -only"
```

The tests create a temporary namespace `BHUNIT` with two databases and remove it when they finish.

## Code conventions

- **Post-conditional commands** only for short, simple conditions: the end of a `$order` loop (`Quit:key=""`),
  an early guard at the start of a method (`Quit:'$isobject(object) ""`), and a skip at the start of a loop body
  (`Continue:id=""`). A condition with `&&` or `||`, or longer than about 40 characters, a `Quit`, `Return` or
  `Continue` in the middle of a method, and a `Set` of several variables use an `If` block. A condition with a
  space in it goes in parentheses (`Continue:(x(a, b))`). The VS Code linter *ObjectScript Quality* flags every
  post-conditional (rule `objectscriptquality:OS0039`, no parameters). It can only be switched off in the VS Code
  *user* settings (`sonarlint.rules` has application scope, so a project's `.vscode/settings.json` does not count):
  `"sonarlint.rules": { "objectscriptquality:OS0039": { "level": "off" } }`, or *Deactivate rule* in the Problems
  panel.
- **Data classes** have no Storage block, so IRIS stores their properties in the order they are declared: new
  properties go at the end (see `tests.StorageLayout`).

## License

MIT. Apache ECharts is licensed under Apache-2.0, see `web/vendor/ECHARTS-LICENSE`.
