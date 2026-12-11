/// Supported entry point for code: the sizing scan, the orphan scan and their schedules. Other
/// classes can change between versions, this one is kept stable. Options are a %DynamicObject.
/// <example>
/// set sc = ##class(isc.bytehunter.API).Scan(.snapshotId, {"mode": "fast", "wait": 1})
/// set sc = ##class(isc.bytehunter.API).OrphanScan(.scanId, {"minAgeDays": 31, "wait": 1})
/// set result = ##class(isc.bytehunter.API).GetOrphanScan(scanId)
/// set sc = ##class(isc.bytehunter.API).Schedule("orphans", {"frequency": "weekly", "day": "sunday", "time": "03:00"}, .taskId)
/// </example>
Class isc.bytehunter.API
{

/// Days of the week for weekly schedules; the Task Manager numbers them from Sunday = 1
Parameter DAYS = "sunday,monday,tuesday,wednesday,thursday,friday,saturday";

/// Take a snapshot. Options: mode (fast or exact, default from Config), wait (1, the default: in
/// this process; 0: in a background job, poll GetSnapshot).
ClassMethod Scan(Output snapshotId As %String, options As %DynamicObject = {{}}) As %Status
{
    Set mode = options.mode
    Quit:(mode'="")&&(mode'="fast")&&(mode'="exact") $$$ERROR($$$GeneralError, "mode must be fast or exact")
    Quit:..Wait(options) ##class(isc.bytehunter.Collector).Run(mode, .snapshotId)
    Quit ##class(isc.bytehunter.Collector).Start(mode, .snapshotId)
}

/// Status, progress and totals of a snapshot, "" when it does not exist
ClassMethod GetSnapshot(snapshotId As %String) As %DynamicObject
{
    Quit ##class(isc.bytehunter.Query).Snapshot(snapshotId)
}

/// Run an orphan scan. Options: minAgeDays (7, 31, 180 or 365; default the OrphanMinAgeDays setting),
/// namespaces (array, default all), analyzers (array, default all), wait (default 1).
ClassMethod OrphanScan(Output scanId As %String, options As %DynamicObject = {{}}) As %Status
{
    Set minAgeDays = options.minAgeDays
    If minAgeDays '= "" {
        Set sc = ##class(isc.bytehunter.Config).CheckMinAge(minAgeDays)
        Quit:$$$ISERR(sc) sc
    }
    Set namespaces = ..List(options.namespaces), analyzers = ..List(options.analyzers)
    Quit:..Wait(options) ##class(isc.bytehunter.orphans.Scanner).Run(minAgeDays, namespaces, analyzers, .scanId)
    Quit ##class(isc.bytehunter.orphans.Scanner).Start(minAgeDays, namespaces, analyzers, .scanId)
}

/// Ask a running orphan scan to stop
ClassMethod CancelOrphanScan(scanId As %String) As %Status
{
    Quit ##class(isc.bytehunter.orphans.Scanner).Cancel(scanId)
}

/// An orphan scan with its totals and findings, "" when it does not exist. <var>namespace</var>
/// limits the findings to one namespace.
ClassMethod GetOrphanScan(scanId As %String, namespace As %String = "") As %DynamicObject
{
    Set scan = ..OrphanScanObject(scanId)
    Quit:scan="" ""
    Set scan.findings = ..GetOrphanFindings(scanId, namespace)
    Quit scan
}

/// All orphan scans, newest first, without their findings
ClassMethod ListOrphanScans() As %DynamicArray
{
    Do ##class(isc.bytehunter.orphans.Scanner).MarkDeadScans()
    Set result = []
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID FROM isc_bytehunter_data.OrphanScan ORDER BY StartTime DESC, ID DESC")
    While rs.%Next() {
        Do result.%Push(..OrphanScanObject(rs.ID))
    }
    Quit result
}

/// The findings of an orphan scan, largest first
ClassMethod GetOrphanFindings(scanId As %String, namespace As %String = "") As %DynamicArray
{
    Set result = []
    Set sql = "SELECT ID, Analyzer, Kind, Namespace, Database, Target, Orphans, Unproven, Bytes, SizeExact, Confidence, AgeProof, Notes"
        _ " FROM isc_bytehunter_data.OrphanFinding WHERE Scan = ?" _ $select(namespace'="": " AND Namespace = ?", 1: "")
        _ " ORDER BY Bytes DESC, Orphans DESC"
    Set rs = $select(namespace'="": ##class(isc.bytehunter.SQL).Exec(sql, scanId, $zconvert(namespace, "U")), 1: ##class(isc.bytehunter.SQL).Exec(sql, scanId))
    While rs.%Next() {
        Set finding = {
            "id": (rs.ID), "analyzer": (rs.Analyzer), "kind": (rs.Kind), "namespace": (rs.Namespace),
            "database": (rs.Database), "target": (rs.Target), "orphans": (+rs.Orphans), "unproven": (+rs.Unproven),
            "bytes": (rs.Bytes), "confidence": (rs.Confidence), "ageProof": (rs.AgeProof), "notes": (rs.Notes)
        }
        Do finding.%Set("sizeExact", rs.SizeExact, "boolean")
        // deleting: whether its orphans can be deleted (else why not), and its latest deletion or check
        Set why = ##class(isc.bytehunter.orphans.Cleaner).NotDeletable(##class(isc.bytehunter.data.OrphanFinding).%OpenId(rs.ID))
        Do finding.%Set("deletable", why="", "boolean")
        Set finding.notDeletable = why
        Set last = ##class(isc.bytehunter.data.Deletion).LatestOf(rs.ID, 1)
        Set finding.deletion = $select(last="": "", 1: ..GetDeletion(last))
        // what other deletions removed of it: from another scan's finding, or with the bodies that held it
        Set finding.deletedElsewhere = ##class(isc.bytehunter.orphans.Cleaner).DeletedElsewhere(##class(isc.bytehunter.data.OrphanFinding).%OpenId(rs.ID))
        Do result.%Push(finding)
    }
    Quit result
}

/// Candidate keys (object IDs for the interop analyzer) of a finding, at most <var>max</var> (0 = all)
ClassMethod GetCandidates(findingId As %String, max As %Integer = 1000) As %DynamicArray
{
    Set result = []
    Set scanId = ##class(isc.bytehunter.data.OrphanFinding).ScanGetStored(findingId)
    Quit:scanId="" result
    Set candidates = ##class(isc.bytehunter.data.OrphanScan).#CANDIDATES, key = ""
    For {
        Set key = $order(@candidates@(scanId, findingId, key))
        If (key="") || (max && (result.%Size()>=max)) {
            Quit
        }
        Do result.%Push(key)
    }
    Quit result
}

ClassMethod DeleteOrphanScan(scanId As %String) As %Status
{
    Quit:##class(isc.bytehunter.data.OrphanScan).StatusGetStored(scanId)="running" $$$ERROR($$$GeneralError, "Orphan scan is still running")
    Quit ##class(isc.bytehunter.data.OrphanScan).%DeleteId(scanId)
}

/// Delete the orphans of a finding ("Byte Killer"): needs the CleanupEnabled setting and the
/// ByteHunter_Cleanup:USE privilege. Options: confirm ("yes", required to delete), checkOnly (1: check every
/// candidate again without deleting, no confirm needed), export (default 1: export each candidate before
/// deleting it), wait (default 1; 0: in a background job, poll GetDeletion).
ClassMethod DeleteOrphans(Output deletionId As %String, findingId As %String, options As %DynamicObject = {{}}) As %Status
{
    Set deletionId = "", checkOnly = ''options.checkOnly
    Quit:'checkOnly&&(options.confirm'="yes") $$$ERROR($$$GeneralError, "Deleting needs the confirmation ""yes""")
    Set export = $select(options.%IsDefined("export"): ''options.export, 1: 1)
    Quit:..Wait(options) ##class(isc.bytehunter.orphans.Cleaner).Run(findingId, checkOnly, export, .deletionId)
    Quit ##class(isc.bytehunter.orphans.Cleaner).Start(findingId, checkOnly, export, .deletionId)
}

/// A deletion (or check) with its progress and result, "" when it does not exist. <var>reasons</var>: how
/// many skipped candidates to list with why they were skipped.
ClassMethod GetDeletion(deletionId As %String, reasons As %Integer = 20) As %DynamicObject
{
    // a deletion whose process is gone shows as failed, not as running for good
    Do ##class(isc.bytehunter.orphans.Cleaner).Reconcile()
    Set deletion = ##class(isc.bytehunter.data.Deletion).%OpenId(deletionId)
    Quit:'$isobject(deletion) ""
    Set result = {
        "id": (deletion.%Id()), "finding": (deletion.Finding), "scan": (deletion.Scan), "analyzer": (deletion.Analyzer), "kind": (deletion.Kind),
        "target": (deletion.Target), "namespace": (deletion.Namespace), "database": (deletion.Database),
        "user": (deletion.Username), "status": (deletion.Status), "startTime": (deletion.StartTime), "endTime": (deletion.EndTime),
        "progress": (deletion.Progress), "progressText": (deletion.ProgressText), "message": (deletion.Message),
        "deleted": (deletion.Deleted), "skipped": (deletion.Skipped), "bytes": (deletion.Bytes),
        "exportFolder": (deletion.ExportFolder), "exportBytes": (deletion.ExportBytes), "exportsRemoved": (deletion.ExportsRemoved),
        "exportsRemovedBy": (deletion.ExportsRemovedBy), "restored": (deletion.Restored), "restoredBy": (deletion.RestoredBy), "skippedKeys": []
    }
    Do result.%Set("checkOnly", deletion.CheckOnly, "boolean"), result.%Set("export", deletion.Export, "boolean")
    Do result.%Set("audited", deletion.Audited, "boolean")
    Set keys = ##class(isc.bytehunter.data.Deletion).#KEYS, key = ""
    For {
        Set key = $order(@keys@(deletionId, key), 1, info)
        If (key="") || (result.skippedKeys.%Size()>=reasons) {
            Quit
        }
        Do:$list(info, 1)="skipped" result.skippedKeys.%Push({"key": (key), "reason": ($listget(info, 3))})
    }
    Quit result
}

/// Where Byte Killer's exports go, and the room there: folder, setting, freeMB, minFreeMB, exportsMB, retentionDays
ClassMethod ExportInfo() As %DynamicObject
{
    Quit ##class(isc.bytehunter.orphans.Cleaner).ExportInfo()
}

/// Set the export folder ("" for the default, next to byte-hunter's database). Needs ByteHunter_Cleanup:USE.
ClassMethod SetExportFolder(folder As %String) As %Status
{
    Quit ##class(isc.bytehunter.orphans.Cleaner).SetExportFolder(folder)
}

/// Delete the exports of a deletion; it can no longer be restored after that. Needs ByteHunter_Cleanup:USE.
ClassMethod DeleteExports(deletionId As %String) As %Status
{
    Quit ##class(isc.bytehunter.orphans.Cleaner).DeleteExports(deletionId)
}

/// Ask a running deletion to stop after its current batch; what it deleted until then stays deleted
ClassMethod CancelDeletion(deletionId As %String) As %Status
{
    Quit ##class(isc.bytehunter.orphans.Cleaner).Cancel(deletionId)
}

/// Put back what a deletion deleted, from its exports. Needs ByteHunter_Cleanup:USE. Once all of it is back the
/// deletion's status is restored and its finding can be deleted again.
ClassMethod RestoreDeletion(deletionId As %String) As %Status
{
    Quit ##class(isc.bytehunter.orphans.Cleaner).Restore(deletionId)
}

/// Switch Byte Killer (deleting orphans) on or off for the whole instance. Needs ByteHunter_Cleanup:USE;
/// switching on needs options.confirm = "yes".
ClassMethod SwitchCleanup(on As %Boolean, options As %DynamicObject = {{}}) As %Status
{
    Quit ##class(isc.bytehunter.orphans.Cleaner).Switch(on, options.confirm)
}

/// Deleting is switched on (CleanupEnabled) and the current user may delete (ByteHunter_Cleanup:USE)
ClassMethod CanDelete() As %Boolean
{
    Quit ##class(isc.bytehunter.orphans.Cleaner).CanDelete()
}

/// The installed version of byte-hunter, from IPM; "" when it was not installed with IPM
ClassMethod Version() As %String
{
    Try {
        Set version = $classmethod("%IPM.Storage.Module", "NameOpen", "byte-hunter").VersionString
    } Catch {
        Set version = ""
    }
    Quit version
}

/// IRIS for Health, Health Connect or HealthShare: their installed components include "Health"
/// ("Health" on IRIS for Health), plain IRIS has none
ClassMethod IsHealthcare() As %Boolean
{
    Quit $system.Version.GetISCComponents() [ "Health"
}

/// <var>kind</var>: "scan" or "orphans"
ClassMethod IsRunning(kind As %String = "scan") As %Boolean
{
    Quit:kind="orphans" ##class(isc.bytehunter.orphans.Scanner).IsRunning()
    Quit ##class(isc.bytehunter.Collector).IsRunning()
}

/// Create a Task Manager task in the current namespace. <var>kind</var>: "scan" or "orphans".
/// Options: frequency (daily, the default, or weekly), day (for weekly, default sunday), time
/// (hh:mm, default 02:00 for scan, 03:00 for orphans), and the task's settings: mode for scan;
/// minAgeDays, namespaces and analyzers (arrays) for orphans.
ClassMethod Schedule(kind As %String, options As %DynamicObject = {{}}, Output taskId As %String) As %Status
{
    Set taskId = ""
    If kind = "scan" {
        Set settings = ##class(isc.bytehunter.Task).%New()
        Set:options.mode'="" settings.Mode = options.mode
        Quit:(settings.Mode'="fast")&&(settings.Mode'="exact") $$$ERROR($$$GeneralError, "mode must be fast or exact")
        Set name = ##class(isc.bytehunter.Task).#TaskName, description = "Takes a byte-hunter disk usage snapshot"
    } ElseIf kind = "orphans" {
        Set settings = ##class(isc.bytehunter.orphans.Task).%New()
        If options.minAgeDays '= "" {
            Set sc = ##class(isc.bytehunter.Config).CheckMinAge(options.minAgeDays)
            Quit:$$$ISERR(sc) sc
            Set settings.MinAgeDays = options.minAgeDays
        }
        Set settings.Namespaces = ..List(options.namespaces), settings.Analyzers = ..List(options.analyzers)
        Set name = ##class(isc.bytehunter.orphans.Task).#TaskName, description = "Runs a byte-hunter orphan scan (read-only)"
    } Else {
        Quit $$$ERROR($$$GeneralError, "kind must be scan or orphans")
    }
    Set frequency = $select(options.frequency="": "daily", 1: $zconvert(options.frequency, "L"))
    If (frequency'="daily") && (frequency'="weekly") {
        Quit $$$ERROR($$$GeneralError, "frequency must be daily or weekly")
    }
    Set time = $select(options.time'="": options.time, kind="orphans": "03:00", 1: "02:00")
    Set seconds = $ztimeh(time, 2, "")
    Quit:seconds="" $$$ERROR($$$GeneralError, "time must be hh:mm, not "_time)
    Set day = 0
    If frequency = "weekly" {
        Set dayName = $select(options.day="": "sunday", 1: $zconvert(options.day, "L"))
        Set day = $listfind($listfromstring(..#DAYS), dayName)
        Quit:'day $$$ERROR($$$GeneralError, "day must be one of "_..#DAYS)
    }

    Set task = ##class(%SYS.Task).%New()
    Set task.Name = name
    Set task.Description = description
    Set task.NameSpace = $namespace
    Set task.TaskClass = settings.%ClassName(1)
    Set task.TimePeriod = $select(frequency="weekly": 1, 1: 0)
    Set task.TimePeriodEvery = 1
    Set task.TimePeriodDay = $select(day: day, 1: "")
    Set task.DailyFrequency = 0
    Set task.DailyStartTime = seconds
    Set sc = task.AssignSettings(settings)
    Quit:$$$ISERR(sc) sc
    Set sc = task.%Save()
    Set:$$$ISOK(sc) taskId = task.%Id()
    Quit sc
}

ClassMethod OrphanScanObject(scanId As %String) As %DynamicObject [ Private ]
{
    Set scan = ##class(isc.bytehunter.data.OrphanScan).%OpenId(scanId)
    Quit:'$isobject(scan) ""
    &sql(SELECT COUNT(*), SUM(Bytes), SUM(CASE WHEN Confidence = 'high' THEN Bytes ELSE 0 END), SUM(Orphans), SUM(Unproven)
         INTO :findings, :bytes, :highBytes, :count, :unproven FROM isc_bytehunter_data.OrphanFinding WHERE Scan = :scanId)
    Quit {
        "id": (scan.%Id()), "status": (scan.Status), "startTime": (scan.StartTime), "endTime": (scan.EndTime),
        "progress": (scan.Progress), "progressText": (scan.ProgressText), "message": (scan.Message),
        "minAgeDays": (scan.MinAgeDays), "cutoff": (scan.Cutoff),
        "namespaces": (..Array(scan.Namespaces)), "analyzers": (..Array(scan.Analyzers)), "snapshot": (scan.Snapshot),
        "findingCount": (+$get(findings)), "orphans": (+$get(count)), "unproven": (+$get(unproven)),
        "bytes": (+$get(bytes)), "highConfidenceBytes": (+$get(highBytes))
    }
}

/// Wait for the scan, unless options.wait is 0
ClassMethod Wait(options As %DynamicObject) As %Boolean [ Private ]
{
    Quit $select(options.%IsDefined("wait"): ''options.wait, 1: 1)
}

/// A %DynamicArray (or a comma separated string) as a comma separated string
ClassMethod List(value) As %String [ Private ]
{
    Quit:'$isobject(value) $get(value)
    Set text = "", iter = value.%GetIterator()
    While iter.%GetNext(, .item) {
        Set text = text _ $select(text="": "", 1: ",") _ item
    }
    Quit text
}

ClassMethod Array(list As %String) As %DynamicArray [ Private ]
{
    Set result = []
    For i = 1:1:$length(list, ",") {
        Do:$piece(list, ",", i)'="" result.%Push($piece(list, ",", i))
    }
    Quit result
}

}
