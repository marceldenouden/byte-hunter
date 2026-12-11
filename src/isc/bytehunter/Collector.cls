/// Runs a disk usage scan and stores the results as a snapshot.
/// <example>
/// // in the foreground
/// set sc = ##class(isc.bytehunter.Collector).Run("fast", .id)
/// // in the background, poll the snapshot for progress
/// set sc = ##class(isc.bytehunter.Collector).Start("exact", .id)
/// </example>
Class isc.bytehunter.Collector Extends %RegisteredObject
{

Property Snapshot As isc.bytehunter.data.Snapshot;

Property Verbose As %Boolean [ InitialExpression = 0 ];

/// Database information, see isc.bytehunter.collect.Databases
Property Databases As %String [ MultiDimensional ];

/// Prepared INSERT statements by table name and column list
Property Statements As %String [ MultiDimensional ];

/// See the ShareSystemDatabases setting in isc.bytehunter.Config
Property ShareSystem As %Boolean [ InitialExpression = 1 ];

/// Run a scan in the current process
ClassMethod Run(mode As %String = "", Output snapshotId As %String, verbose As %Boolean = 0) As %Status
{
    Set sc = ..CreateSnapshot(mode, .snapshotId)
    Quit:$$$ISERR(sc) sc
    Quit ..Execute(snapshotId, verbose)
}

/// Start a scan in a background job and return the snapshot id straight away
ClassMethod Start(mode As %String = "", Output snapshotId As %String) As %Status
{
    If ..IsRunning() {
        Quit $$$ERROR($$$GeneralError, "A scan is already running")
    }
    Set sc = ..CreateSnapshot(mode, .snapshotId)
    Quit:$$$ISERR(sc) sc
    Job ..Execute(snapshotId)::5
    If '$test {
        Do ..Fail(snapshotId, "Could not start background job")
        Quit $$$ERROR($$$GeneralError, "Could not start background job")
    }
    Quit $$$OK
}

/// True while a scan holds the scan lock
ClassMethod IsRunning() As %Boolean
{
    Lock +^isc.bytehunter.Scan:0
    Quit:'$test 1
    Lock -^isc.bytehunter.Scan
    Quit 0
}

/// A running scan always holds the scan lock. When the lock is free, snapshots still marked
/// running belong to a scan process that ended without recording an error (killed, out of
/// memory, instance restart): mark them failed, so nobody waits for them forever.
/// Queued snapshots whose job never took the lock within 5 minutes are marked failed too.
ClassMethod MarkDeadScans()
{
    Lock +^isc.bytehunter.Scan:0
    Quit:'$test
    Set message = "Scan process ended unexpectedly, no error was recorded"
    &sql(UPDATE isc_bytehunter_data.Snapshot SET Status = 'failed', Message = :message, EndTime = {fn NOW()} WHERE Status = 'running')
    // five minutes ago as an ODBC timestamp
    Set now = $horolog, seconds = $piece(now, ",", 2) - 300, days = +now
    If seconds<0 {
        Set days = days - 1, seconds = seconds + 86400
    }
    Set cutoff = $zdatetime(days_","_seconds, 3)
    &sql(UPDATE isc_bytehunter_data.Snapshot SET Status = 'failed', Message = 'Scan did not start', EndTime = {fn NOW()} WHERE Status = 'queued' AND StartTime < :cutoff)
    Lock -^isc.bytehunter.Scan
}

ClassMethod CreateSnapshot(mode As %String, Output snapshotId As %String) As %Status [ Private ]
{
    Set:mode="" mode = ##class(isc.bytehunter.Config).Get("DefaultMode")
    Set snapshot = ##class(isc.bytehunter.data.Snapshot).%New()
    Set snapshot.Mode = mode
    Set sc = snapshot.%Save()
    Set snapshotId = snapshot.%Id()
    Quit sc
}

ClassMethod Fail(snapshotId As %String, message As %String) [ Private ]
{
    Set snapshot = ##class(isc.bytehunter.data.Snapshot).%OpenId(snapshotId)
    Quit:'$isobject(snapshot)
    Set snapshot.Status = "failed"
    Set snapshot.Message = message
    Set snapshot.EndTime = $zdatetime($horolog, 3)
    Do snapshot.%Save()
}

/// Seconds a scan waits for the scan lock. IsRunning and MarkDeadScans hold it for a moment, and
/// the REST call that starts a scan runs MarkDeadScans right after starting the job, so a job that
/// does not wait fails with "A scan is already running" although none is.
Parameter LOCKWAIT = 10;

/// Scan into an existing (queued) snapshot
ClassMethod Execute(snapshotId As %String, verbose As %Boolean = 0) As %Status
{
    Lock +^isc.bytehunter.Scan:..#LOCKWAIT
    If '$test {
        Do ..Fail(snapshotId, "A scan is already running")
        Quit $$$ERROR($$$GeneralError, "A scan is already running")
    }
    // we hold the lock, so snapshots still marked running belong to a scan that died
    Do ..MarkDeadScans()

    Set collector = ..%New()
    Set collector.Verbose = verbose
    Set sc = collector.Scan(snapshotId)
    Lock -^isc.bytehunter.Scan
    Quit sc
}

Method Scan(snapshotId As %String) As %Status
{
    Set sc = $$$OK
    Try {
        Set ..Snapshot = ##class(isc.bytehunter.data.Snapshot).%OpenId(snapshotId, , .sc)
        $$$ThrowOnError(sc)
        // rows left under this ID by an earlier snapshot table would collide with ours
        $$$ThrowOnError(##class(isc.bytehunter.data.Snapshot).DeleteRows(snapshotId))
        Set ..Snapshot.Status = "running"
        Set ..Snapshot.StartTime = $zdatetime($horolog, 3)
        Set ..Snapshot.JobId = $job
        Set ..Snapshot.Host = $system.INetInfo.LocalHostName()
        Set ..Snapshot.Instance = $piece($system, ":", 2)
        Set ..Snapshot.IRISVersion = $zversion
        Set ..ShareSystem = ''##class(isc.bytehunter.Config).Get("ShareSystemDatabases")
        Do ..Progress(1, "Reading database list")

        $$$ThrowOnError(##class(isc.bytehunter.collect.Databases).Collect(.dbs))
        Kill ..Databases
        Merge ..Databases = dbs
        Kill ^||bh.globals, ^||bh.shared, ^||bh.counters, ^||bh.latest
        Do ##class(isc.bytehunter.data.CounterHistory).Latest(.latest)
        Merge ^||bh.latest = latest
        Do ..ScanDatabases()

        $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.namespaces))
        Set total = 0, ns = ""
        For {
            Set ns = $order(namespaces(ns))
            Quit:ns=""
            Set total = total + 1
        }
        Set done = 0
        For {
            Set ns = $order(namespaces(ns))
            Quit:ns=""
            Do ..Progress(70 + (done / total * 29), "Analysing namespace "_ns)
            Do ..ScanNamespace(ns)
            Set done = done + 1
        }

        Set ..Snapshot.NamespaceCount = total
        Set ..Snapshot.Status = "completed"
        Set ..Snapshot.EndTime = $zdatetime($horolog, 3)
        Do ..Progress(100, "Completed")
    } Catch ex {
        Set sc = ex.AsStatus()
        If $isobject(..Snapshot) {
            Set ..Snapshot.Status = "failed"
            Set ..Snapshot.Message = $system.Status.GetErrorText(sc)
            Set ..Snapshot.EndTime = $zdatetime($horolog, 3)
            Do ..Snapshot.%Save()
        }
    }
    Kill ^||bh.globals, ^||bh.shared, ^||bh.counters, ^||bh.latest
    Quit sc
}

/// Physical layer: one DatabaseStat per database, one GlobalStat per global
Method ScanDatabases() [ Private ]
{
    Set mode = ..Snapshot.Mode
    Set total = 0, name = ""
    For {
        Set name = $order(..Databases(name))
        Quit:name=""
        Set total = total + 1
    }
    Set done = 0, fileMB = 0, freeMB = 0, allocatedMB = 0
    For {
        Set name = $order(..Databases(name))
        Quit:name=""
        Kill db
        Merge db = ..Databases(name)
        Do ..Progress(2 + (done / total * 68), "Scanning globals in "_name)
        Set done = done + 1

        Set dbAllocated = "", dbUsed = "", count = ""
        If db("Mounted") && 'db("IsRemote") {
            Set sc = ##class(isc.bytehunter.collect.Globals).Collect(db("Directory"), mode, .globals)
            If $$$ISERR(sc) {
                Set db("Error") = $system.Status.GetErrorText(sc)
            } Else {
                Set dbAllocated = 0, dbUsed = $select(mode="exact": 0, 1: ""), count = 0
                Set global = ""
                For {
                    Set global = $order(globals(global), 1, sizes)
                    Quit:global=""
                    Set count = count + 1
                    Set dbAllocated = dbAllocated + $list(sizes, 1)
                    Set:mode="exact" dbUsed = dbUsed + $list(sizes, 2)
                    Set ^||bh.globals(name, global) = sizes
                    Do ..Insert("GlobalStat", "Snapshot,Database,Name,AllocatedMB,UsedMB", ..Snapshot.%Id(), name, global, $list(sizes, 1), $list(sizes, 2))
                }
            }
        }
        Do ..Insert("DatabaseStat", "Snapshot,Name,Directory,SizeMB,MaxSizeMB,FreeMB,ExpansionMB,BlockSize,AllocatedMB,UsedMB,GlobalCount,Mounted,ReadOnly,IsSystem,IsRemote,Error,StreamFolder,StreamMB,StreamFiles",
            ..Snapshot.%Id(), name, db("Directory"), $get(db("SizeMB")), $get(db("MaxSizeMB")), $get(db("FreeMB")), $get(db("ExpansionMB")), $get(db("BlockSize")),
            dbAllocated, dbUsed, count, db("Mounted"), $get(db("ReadOnly"), 0), db("IsSystem"), db("IsRemote"), db("Error"),
            $get(db("StreamFolder")), $get(db("StreamMB")), $get(db("StreamFiles")))
        Set fileMB = fileMB + $get(db("SizeMB")), freeMB = freeMB + $get(db("FreeMB")), allocatedMB = allocatedMB + dbAllocated
    }
    Set ..Snapshot.DatabaseCount = total
    Set ..Snapshot.TotalFileMB = fileMB
    Set ..Snapshot.TotalFreeMB = freeMB
    Set ..Snapshot.TotalAllocatedMB = allocatedMB
}

/// Logical layer: which globals the namespace sees, the class that owns them and their category
Method ScanNamespace(namespace As %String) [ Private ]
{
    Set sc = ##class(isc.bytehunter.collect.Namespaces).Configuration(namespace, .roles, .slm)
    Quit:$$$ISERR(sc)
    // a namespace we cannot enter (no privileges) still gets its databases and globals, just no classes
    Do ##class(isc.bytehunter.collect.Classes).Collect(namespace, .owners, .objects, .counters)

    Set db = ""
    For {
        Set db = $order(^||bh.globals(db))
        Quit:db=""
        Set dirKey = ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(..Databases(db, "Directory"))
        Set isSystem = ..Databases(db, "IsSystem")
        Set count = 0, allocated = 0, used = ""
        Kill rows
        Set global = ""
        For {
            Set global = $order(^||bh.globals(db, global), 1, sizes)
            Quit:global=""
            Set mapped = $data(slm(global)) > 0
            If '$data(slm(global, db)) {
                // few distinct directories, so cache their canonical form
                Set dest = ##class(isc.bytehunter.collect.Namespaces).Resolve(namespace, global)
                If '$data(destKeys(dest), destKey) {
                    Set destKey = ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(dest), destKeys(dest) = destKey
                }
                Continue:destKey'=dirKey
            }

            Set owner = $get(owners(global))
            Set class = $listget(owner, 1), classCount = +$listget(owner, 2)
            Set category = ##class(isc.bytehunter.Categorizer).Category(global, class, isSystem)
            // code globals are owned by the class compiler (^oddCOM -> %Dictionary.CompiledClass), not interesting
            If category=##class(isc.bytehunter.Categorizer).#CODE {
                Set (class, classCount) = ""
            }
            // held back until we know whether this database can be shared across namespaces
            Set rows(global) = $listbuild(class, classCount, category, $list(sizes, 1), $list(sizes, 2), mapped)
            Set count = count + 1
            Set allocated = allocated + $list(sizes, 1)
            Set:($list(sizes, 2)'="") used = used + $list(sizes, 2)
            Do:class'="" ..AddToClass(.classes, class, category, isSystem, sizes)
        }

        // system databases are seen by every namespace: store each distinct view once. The rows
        // include the subscript mapped flag, so namespaces with different mappings get their own variant.
        Set variant = $select(..ShareSystem && isSystem && count: ..ShareDatabase(db, .rows, count), 1: 0)
        If 'variant {
            Set global = ""
            For {
                Set global = $order(rows(global), 1, row)
                Quit:global=""
                Do ..Insert("NamespaceGlobal", "Snapshot,Namespace,Database,GlobalName,AllocatedMB,UsedMB,ClassName,ClassCount,Category,IsSystem,SubscriptMapped",
                    ..Snapshot.%Id(), namespace, db, global, $list(row, 4), $list(row, 5), $list(row, 1), $list(row, 2), $list(row, 3), isSystem, $list(row, 6))
            }
        }
        If count || $data(roles(db)) {
            Do ..Insert("NamespaceDatabase", "Snapshot,Namespace,Database,Roles,IsSystem,GlobalCount,AllocatedMB,UsedMB,SharedVariant",
                ..Snapshot.%Id(), namespace, db, $get(roles(db), "mapped"), isSystem, count, allocated, used, variant)
        }
    }
    // per class totals, with the object count of the extent
    Set class = ""
    For {
        Set class = $order(classes(class), 1, totals)
        Quit:class=""
        Set count = $get(objects(class))
        Do ..Insert("ClassStat", "Snapshot,Namespace,ClassName,Category,IsSystem,GlobalCount,AllocatedMB,UsedMB,ObjectCount,CountMethod",
            ..Snapshot.%Id(), namespace, class, $list(totals, 1), $list(totals, 2), $list(totals, 3), $list(totals, 4), $list(totals, 5), $listget(count, 1), $listget(count, 2))
    }

    Do ..StoreCounters(namespace, .counters, .destKeys)

    // configured databases that could not be scanned (unmounted, remote) still show up
    Set db = ""
    For {
        Set db = $order(roles(db))
        Quit:db=""
        Continue:$data(^||bh.globals(db))
        Do ..Insert("NamespaceDatabase", "Snapshot,Namespace,Database,Roles,IsSystem,GlobalCount,AllocatedMB,UsedMB",
            ..Snapshot.%Id(), namespace, db, roles(db), ##class(isc.bytehunter.collect.Databases).IsSystem(db), "", "", "")
    }
}

/// Add the counters (see collect.Classes) that are new or changed since their latest row to
/// data.CounterHistory, for the orphan scan's age proof. A counter is physical: the first namespace
/// that sees it in a database records it. System databases are left out.
/// <var>destKeys</var>: the directory keys ScanNamespace already resolved.
Method StoreCounters(namespace As %String, ByRef counters, ByRef destKeys) [ Private ]
{
    // read just now, after the snapshot started: the value existed at this time
    Set now = $zdatetime($horolog, 3)
    Set db = ""
    For {
        Set db = $order(^||bh.globals(db))
        Quit:db=""
        Set dbByKey(##class(isc.bytehunter.collect.Namespaces).DirectoryKey(..Databases(db, "Directory"))) = db
    }
    Set location = ""
    For {
        Set location = $order(counters(location), 1, info)
        Quit:location=""
        // the counter is the global's top node, which subscript level mappings do not move
        Set dest = ##class(isc.bytehunter.collect.Namespaces).Resolve(namespace, ##class(isc.bytehunter.collect.Classes).GlobalName(location))
        Continue:dest=""
        If '$data(destKeys(dest), key) {
            Set key = ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(dest), destKeys(dest) = key
        }
        Set db = $get(dbByKey(key))
        If (db="") || ..Databases(db, "IsSystem") || $data(^||bh.counters(db, location)) {
            Continue
        }
        Set ^||bh.counters(db, location) = ""
        // unchanged: the latest row still gives its value
        If $get(^||bh.latest(db, location))=$list(info, 3) {
            Continue
        }
        Do ..Insert("CounterHistory", "Database,Location,Kind,ClassName,Namespace,ReadAt,Value,Snapshot",
            db, location, $list(info, 1), $list(info, 2), namespace, now, $list(info, 3), ..Snapshot.%Id())
    }
}

/// classes(class) = $lb(category, isSystem, globalCount, allocatedMB, usedMB)
ClassMethod AddToClass(ByRef classes, class As %String, category As %String, isSystem As %Boolean, sizes As %List) [ Private ]
{
    Set totals = $get(classes(class), $listbuild(category, 1, 0, 0, ""))
    // a class is system only when all of its globals are
    Set $list(totals, 2) = $list(totals, 2) && isSystem
    Set $list(totals, 3) = $list(totals, 3) + 1
    Set $list(totals, 4) = $list(totals, 4) + $list(sizes, 1)
    Set:($list(sizes, 2)'="") $list(totals, 5) = $list(totals, 5) + $list(sizes, 2)
    Set classes(class) = totals
}

/// Store the globals a namespace sees in system database <var>db</var> once per distinct view,
/// instead of once per namespace. Namespaces see a system database in a few different ways (%SYS
/// sees all of IRISSYS, the others only its ^% globals; interoperability namespaces see more of
/// ENSLIB), so each distinct view is a variant: ^||bh.shared(db, variant, global) = row, with the
/// number of globals in ^||bh.shared(db, variant).
/// <p>When <var>rows</var> (row = $lb(class, classCount, category, allocatedMB, usedMB, mapped)) is
/// exactly an existing variant, global for global, this returns that variant. Otherwise it stores
/// <var>rows</var> as a new variant in SharedGlobal and returns its number. Either way the caller
/// writes no NamespaceGlobal rows for this namespace and database.
Method ShareDatabase(db As %String, ByRef rows, count As %Integer) As %Integer [ Private ]
{
    Set variant = ""
    For {
        Set variant = $order(^||bh.shared(db, variant), 1, variantCount)
        Quit:variant=""
        Continue:variantCount'=count
        Set same = 1, global = ""
        For {
            Set global = $order(rows(global), 1, row)
            If (global="") || 'same {
                Quit
            }
            If row'=$get(^||bh.shared(db, variant, global)) {
                Set same = 0
            }
        }
        Return:same variant
    }

    Set variant = $order(^||bh.shared(db, ""), -1) + 1
    Set ^||bh.shared(db, variant) = count
    Set global = ""
    For {
        Set global = $order(rows(global), 1, row)
        Quit:global=""
        Set ^||bh.shared(db, variant, global) = row
        Do ..Insert("SharedGlobal", "Snapshot,Database,Variant,GlobalName,AllocatedMB,UsedMB,ClassName,ClassCount,Category,IsSystem,SubscriptMapped",
            ..Snapshot.%Id(), db, variant, global, $list(row, 4), $list(row, 5), $list(row, 1), $list(row, 2), $list(row, 3), ..Databases(db, "IsSystem"), $list(row, 6))
    }
    Quit variant
}

/// INSERT a row into isc_bytehunter_data.<var>table</var>
Method Insert(table As %String, columns As %String, values... As %String) [ Private ]
{
    // per column list too: NamespaceDatabase is written with and without SharedVariant, and a statement
    // prepared for the one fails on the other (SQLCODE -400, a value missing)
    Set statement = $get(..Statements(table, columns))
    If '$isobject(statement) {
        Set marks = "?"
        For i = 2:1:$length(columns, ",") {
            Set marks = marks _ ",?"
        }
        Set statement = ##class(isc.bytehunter.SQL).Prepare("INSERT INTO isc_bytehunter_data."_table_" ("_columns_") VALUES ("_marks_")")
        Set ..Statements(table, columns) = statement
    }
    Do ##class(isc.bytehunter.SQL).Check(statement.%Execute(values...))
}

Method Progress(percent As %Numeric, text As %String) [ Private ]
{
    Set ..Snapshot.Progress = percent \ 1
    Set ..Snapshot.ProgressText = text
    $$$ThrowOnError(..Snapshot.%Save())
    Write:..Verbose $justify(..Snapshot.Progress, 3), "% ", text, !
}

}
