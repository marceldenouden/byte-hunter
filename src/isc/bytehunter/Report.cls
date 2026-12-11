/// Terminal interface to byte-hunter.
/// <example>
/// do ##class(isc.bytehunter.Report).Scan()           ; scan in fast mode and show the summary
/// do ##class(isc.bytehunter.Report).Show()           ; instance summary of the latest snapshot
/// do ##class(isc.bytehunter.Report).Show("USER")     ; detail of one namespace
/// do ##class(isc.bytehunter.Report).Compare(1, 2)    ; growth between two snapshots
/// do ##class(isc.bytehunter.Report).Classes("USER")  ; class growth over the last 30 days
/// do ##class(isc.bytehunter.Report).ClassHistory("USER", "MyApp.Order")
/// do ##class(isc.bytehunter.Report).List()           ; all snapshots
/// do ##class(isc.bytehunter.Report).DSTime("USER")    ; pending IRIS BI changes in ^OBJ.DSTIME
/// do ##class(isc.bytehunter.Report).Show("USER",,,, "Interoperability,HealthShare")  ; without Interop and HealthShare data
/// </example>
/// <var>hide</var> leaves out categories, comma separated: "Interoperability", "HealthShare" or any
/// other category. "Interop" and "HS" are short for the first two.
Class isc.bytehunter.Report
{

/// Scan the instance in the foreground. <var>mode</var> is fast (default) or exact.
ClassMethod Scan(mode As %String = "") As %Status
{
    Set sc = ##class(isc.bytehunter.Collector).Run(mode, .id, 1)
    If $$$ISERR(sc) {
        Do $system.Status.DisplayError(sc)
        Quit sc
    }
    Write !
    Do ..Show(, id)
    Quit sc
}

/// Show the instance summary, or the detail of <var>namespace</var>.
/// Uses the latest completed snapshot unless <var>snapshotId</var> is given.
ClassMethod Show(namespace As %String = "", snapshotId As %String = "", includeSystem As %Boolean = 0, top As %Integer = 20, hide As %String = "")
{
    Set id = ..SnapshotId(snapshotId)
    Quit:id=""
    Try {
        Do ..Header(id)
        If namespace = "" {
            Do ..ShowInstance(id, includeSystem, ..HideList(hide))
        } Else {
            Do ..ShowNamespace(id, $zconvert(namespace, "U"), includeSystem, top, ..HideList(hide))
        }
    } Catch ex {
        Write !, "Error: ", ex.DisplayString(), !
    }
}

/// Largest globals of a namespace
ClassMethod Top(namespace As %String = {$namespace}, top As %Integer = 20, snapshotId As %String = "", includeSystem As %Boolean = 0, hide As %String = "")
{
    Set id = ..SnapshotId(snapshotId)
    Quit:id=""
    Set detail = ##class(isc.bytehunter.Query).Namespace(id, $zconvert(namespace, "U"), includeSystem, top, ..HideList(hide))
    Do ..PrintGlobals(detail.globals)
}

/// Growth between two snapshots. Defaults to the two latest completed snapshots.
ClassMethod Compare(fromId As %String = "", toId As %String = "", top As %Integer = 20, hide As %String = "")
{
    If (fromId = "") || (toId = "") {
        Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT TOP 2 ID FROM isc_bytehunter_data.Snapshot WHERE Status = 'completed' ORDER BY StartTime DESC, ID DESC")
        Do rs.%Next()
        Set toId = rs.ID
        Do rs.%Next()
        Set fromId = rs.ID
    }
    If (fromId = "") || (toId = "") {
        Write "Need two completed snapshots to compare", !
        Quit
    }
    Set hide = ..HideList(hide)
    Set result = ##class(isc.bytehunter.Query).Compare(fromId, toId, top, hide)
    Write "Snapshot ", fromId, " (", result.from.startTime, ") -> ", toId, " (", result.to.startTime, ")", !!
    Write "Databases", !
    Do ..Line($listbuild("Database", -20, "File MB", 12, "Delta", 12, "Allocated MB", 14, "Delta", 12))
    Set iter = result.databases.%GetIterator()
    While iter.%GetNext(, .db) {
        Do ..Line($listbuild(db.name, -20, ..MB(db.toSizeMB), 12, ..Delta(db.deltaSizeMB), 12, ..MB(db.toAllocatedMB), 14, ..Delta(db.deltaAllocatedMB), 12))
    }
    Write !, "Globals that changed most", ..Scope(1, hide), !
    Do ..Line($listbuild("Global", -40, "Database", -16, "From MB", 12, "To MB", 12, "Delta", 12))
    Set iter = result.globals.%GetIterator()
    While iter.%GetNext(, .g) {
        Do ..Line($listbuild("^"_g.global, -40, g.database, -16, ..MB(g.fromMB), 12, ..MB(g.toMB), 12, ..Delta(g.deltaMB), 12))
    }
}

/// Classes in a namespace that grew most in the last <var>days</var> days (0 = all snapshots)
ClassMethod Classes(namespace As %String = {$namespace}, days As %Integer = 30, top As %Integer = 20, snapshotId As %String = "", includeSystem As %Boolean = 0, hide As %String = "")
{
    Set id = ..SnapshotId(snapshotId)
    Quit:id=""
    Set hide = ..HideList(hide)
    Set result = ##class(isc.bytehunter.Query).ClassGrowth(id, $zconvert(namespace, "U"), , days, includeSystem, top, hide)
    Write "Namespace ", result.namespace, ..Scope(includeSystem, hide), ": ", result.snapshots.%Size(), " snapshots over ", result.days, " days"
    Write $select(result.snapshots.%Size()<2: " (need two snapshots for growth)", 1: ""), !!
    Do ..Line($listbuild("Class", -44, "Size MB", 12, "Change", 12, "MB/day", 10, "Objects", 14, "Change", 12, "Bytes/obj", 11, " Category", -18))
    Set iter = result.classes.%GetIterator()
    While iter.%GetNext(, .c) {
        Set objects = $select(c.objects="": "", 1: $fnumber(c.objects, ",")_$select(c.countMethod="ids": "*", 1: ""))
        Do ..Line($listbuild(c.className, -44, ..MB(c.sizeMB), 12, ..Delta(c.deltaMB), 12, c.mbPerDay, 10, objects, 14,
            $select(c.deltaObjects="": "", c.deltaObjects>0: "+"_$fnumber(c.deltaObjects, ","), 1: $fnumber(c.deltaObjects, ",")), 12,
            $select(c.bytesPerObject="": "", 1: $fnumber(c.bytesPerObject, ",")), 11, " "_c.category, -18))
    }
    Write !, "* IDs issued (no bitmap extent index): deleted objects are still counted", !
}

/// Size and object count of one class in every snapshot
ClassMethod ClassHistory(namespace As %String, className As %String)
{
    Set result = ##class(isc.bytehunter.Query).ClassHistory($zconvert(namespace, "U"), className)
    If result.history.%Size() = 0 {
        Write "No data for ", className, " in ", namespace, !
        Quit
    }
    Write className, " in ", result.namespace, " (", result.category, ")", !!
    Do ..Line($listbuild("Snapshot", -10, "Time", -20, "Globals", 9, "Size MB", 12, "Objects", 14, "Bytes/obj", 11))
    Set iter = result.history.%GetIterator()
    While iter.%GetNext(, .h) {
        Set objects = $select(h.objects="": "", 1: $fnumber(h.objects, ",")_$select(h.countMethod="ids": "*", 1: ""))
        Do ..Line($listbuild(h.snapshotId, -10, h.startTime, -20, h.globalCount, 9, ..MB(h.allocatedMB), 12, objects, 14,
            $select(h.bytesPerObject="": "", 1: $fnumber(h.bytesPerObject, ",")), 11))
    }
}

/// Run an orphan scan in the foreground (read-only) and show its findings. <var>minAgeDays</var>:
/// 7, 31, 180 or 365, default the OrphanMinAgeDays setting. <var>namespaces</var> and <var>analyzers</var>:
/// comma separated, default all.
ClassMethod OrphanScan(minAgeDays As %Integer = "", namespaces As %String = "", analyzers As %String = "") As %Status
{
    Set sc = ##class(isc.bytehunter.orphans.Scanner).Run(minAgeDays, namespaces, analyzers, .id, 1)
    If $$$ISERR(sc) {
        Do $system.Status.DisplayError(sc)
        Quit sc
    }
    Write !
    Do ..Orphans(id)
    Quit sc
}

/// The findings of an orphan scan, the latest completed one unless <var>scanId</var> is given
ClassMethod Orphans(scanId As %String = "", namespace As %String = "")
{
    If scanId = "" {
        &sql(SELECT TOP 1 ID INTO :scanId FROM isc_bytehunter_data.OrphanScan WHERE Status = 'completed' ORDER BY StartTime DESC, ID DESC)
        If SQLCODE '= 0 {
            Write "No completed orphan scan yet. Run do ##class(isc.bytehunter.Report).OrphanScan()", !
            Quit
        }
    }
    Set scan = ##class(isc.bytehunter.API).GetOrphanScan(scanId, namespace)
    If scan = "" {
        Write "Orphan scan ", scanId, " not found", !
        Quit
    }
    Set took = ""
    If (scan.startTime '= "") && (scan.endTime '= "") {
        Set start = $zdatetimeh(scan.startTime, 3), end = $zdatetimeh(scan.endTime, 3)
        Set took = ", took " _ ((end - start) * 86400 + $piece(end, ",", 2) - $piece(start, ",", 2)) _ " s"
    }
    Write "Orphan scan #", scan.id, "  ", scan.startTime, "  ", scan.status, took, "  older than ", scan.minAgeDays, " days (before ", scan.cutoff, ")", !
    Write:scan.message'="" scan.message, !
    Write $fnumber(scan.orphans, ","), " orphans, ", ..MB(scan.bytes / 1048576), " MB (", ..MB(scan.highConfidenceBytes / 1048576), " MB high confidence)"
    Write:scan.unproven ", ", $fnumber(scan.unproven, ","), " more whose age could not be proven"
    Write !!
    Do ..Line($listbuild("ID", 7, " Namespace", -17, "Kind", -24, "Class or global", -48, "Orphans", 12, "Unproven", 10, "MB", 11, " Confidence", -12))
    Set iter = scan.findings.%GetIterator()
    While iter.%GetNext(, .f) {
        Do ..Line($listbuild(f.id, 7, " "_f.namespace, -17, f.kind, -24, f.target, -48, $fnumber(f.orphans, ","), 12, $fnumber(f.unproven, ","), 10,
            $select(f.bytes="": "?", 1: ..MB(f.bytes / 1048576)), 11, " "_f.confidence_$select(f.sizeExact: "", 1: ", size estimated"), -30))
    }
    Write !, "Details of a finding: do ##class(isc.bytehunter.Report).OrphanFinding(<ID>)", !
}

/// One finding: how its age was proven, notes, and the first candidates
ClassMethod OrphanFinding(findingId As %String, top As %Integer = 20)
{
    Set finding = ##class(isc.bytehunter.data.OrphanFinding).%OpenId(findingId)
    If '$isobject(finding) {
        Write "Finding ", findingId, " not found", !
        Quit
    }
    Write finding.Kind, ": ", finding.Target, " in ", finding.Namespace, " (", finding.Database, ")", !
    Write $fnumber(finding.Orphans, ","), " orphans, ", $fnumber(finding.Unproven, ","), " unproven, confidence ", finding.Confidence, !
    Write "Age: ", finding.AgeProof, !
    Write "Notes: ", finding.Notes, !
    Set ids = ##class(isc.bytehunter.API).GetCandidates(findingId, top)
    Write "First ", ids.%Size(), $case(finding.Analyzer, "deleted-classes": " globals: ", "global-streams": " stream IDs: ", "file-streams": " files: ", "dstime": " global nodes: ", "dicom-data": " keys: ", : " IDs: "), ..Join(ids), !
}

/// Delete the orphans of a finding ("Byte Killer", needs the CleanupEnabled setting and the
/// ByteHunter_Cleanup:USE privilege): shows the finding and asks to type yes. <var>checkOnly</var> 1 only
/// checks them again; <var>export</var> 0 skips the export of each one before it goes.
ClassMethod DeleteOrphans(findingId As %String, checkOnly As %Boolean = 0, export As %Boolean = 1) As %Status
{
    Do ..OrphanFinding(findingId, 10)
    If 'checkOnly {
        Write !, "This deletes data for good: only the orphans, each checked again just before it goes."
        Write !, "Type yes to delete: "
        Read answer:300
        Write !
        If answer '= "yes" {
            Write "Nothing deleted.", !
            Quit $$$OK
        }
    }
    Set sc = ##class(isc.bytehunter.orphans.Cleaner).Run(findingId, checkOnly, export, .id, 1)
    If $$$ISERR(sc) {
        Do $system.Status.DisplayError(sc)
        Write !
    }
    Do:id'="" ..Deletion(id)
    Quit sc
}

/// All deletions and checks, newest first: their IDs, for Deletion and API.RestoreDeletion
ClassMethod Deletions()
{
    Do ..Line($listbuild("ID", 6, " Started", -21, "Status", -11, "What", -8, "Kind", -22, "Target", -40, "Deleted", 9, "MB", 11, "Export MB", 11))
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID, StartTime, Status, CheckOnly, Kind, Target, Deleted, Bytes, Export, ExportBytes, ExportsRemoved FROM isc_bytehunter_data.Deletion ORDER BY ID DESC")
    While rs.%Next() {
        Set export = $select(rs.CheckOnly||'rs.Export: "", rs.ExportsRemoved'="": "removed", 1: ..MB(rs.ExportBytes / 1048576))
        Do ..Line($listbuild(rs.ID, 6, " "_rs.StartTime, -21, rs.Status, -11, $select(rs.CheckOnly: "check", 1: "delete"), -8, rs.Kind, -22,
            rs.Target, -40, $fnumber(rs.Deleted, ","), 9, ..MB(rs.Bytes / 1048576), 11, export, 11))
    }
    Set info = ##class(isc.bytehunter.API).ExportInfo()
    Write !, "Exports: ", ..MB(info.exportsMB), " MB in ", info.folder, $select(info.freeMB'="": ", "_$fnumber(info.freeMB, ",", 0)_" MB free there", 1: ""), !
    Write "Details: do ##class(isc.bytehunter.Report).Deletion(<ID>)", !
}

/// One deletion (or check): what it did, what it skipped and why, and where its exports are
ClassMethod Deletion(deletionId As %String)
{
    Set d = ##class(isc.bytehunter.API).GetDeletion(deletionId)
    If d = "" {
        Write "Deletion ", deletionId, " not found", !
        Quit
    }
    Set took = ""
    If (d.startTime '= "") && (d.endTime '= "") {
        Set seconds = $system.SQL.Functions.DATEDIFF("s", d.startTime, d.endTime)
        Set took = ", took " _ $select(seconds<120: seconds_" s", 1: (seconds \ 60)_" min "_(seconds # 60)_" s")
    }
    Write $select(d.checkOnly: "Check", 1: "Deletion"), " #", d.id, "  ", d.startTime, "  ", d.status, took, "  by ", d.user, $select(d.message'="": "  "_d.message, 1: ""), !
    Write:d.status="restored" "Restored ", d.restored, " by ", d.restoredBy, !
    Write d.kind, ": ", d.target, " in ", d.namespace, " (", d.database, ")", !
    Write $fnumber(d.deleted, ","), $select(d.checkOnly: " would be deleted, ", 1: " deleted, "), $fnumber(d.skipped, ","), " skipped, ", ..MB(d.bytes / 1048576), " MB", !
    Set iter = d.skippedKeys.%GetIterator()
    While iter.%GetNext(, .skipped) {
        Write "  skipped ", skipped.key, ": ", skipped.reason, !
    }
    If d.export && (d.exportFolder '= "") && 'd.checkOnly {
        If d.exportsRemoved '= "" {
            Write "Its exports were deleted ", d.exportsRemoved, " by ", d.exportsRemovedBy, ": it can no longer be put back", !
        } Else {
            Write "Exports in ", d.exportFolder, ": ", ..MB(d.exportBytes / 1048576), " MB", !
            Write:d.status'="restored" "To put it back: write ##class(isc.bytehunter.API).RestoreDeletion(", d.id, ")", !
            Write "To delete the exports: do ##class(isc.bytehunter.Report).DeleteExports(", d.id, ")", !
        }
    }
}

/// Delete the exports of a deletion, after typing yes: it can no longer be put back after that
ClassMethod DeleteExports(deletionId As %String) As %Status
{
    Do ..Deletion(deletionId)
    Write !, "After this the deletion can no longer be put back. Type yes to delete its exports: "
    Read answer:300
    Write !
    If answer '= "yes" {
        Write "Nothing deleted.", !
        Quit $$$OK
    }
    Set sc = ##class(isc.bytehunter.API).DeleteExports(deletionId)
    If $$$ISERR(sc) {
        Do $system.Status.DisplayError(sc)
        Write !
    } Else {
        Write "Exports deleted.", !
    }
    Quit sc
}

/// All orphan scans
ClassMethod OrphanScans()
{
    Do ..Line($listbuild("ID", 6, " Started", -21, "Status", -12, "Days", 6, "Orphans", 12, "MB", 12))
    Set iter = ##class(isc.bytehunter.API).ListOrphanScans().%GetIterator()
    While iter.%GetNext(, .s) {
        Do ..Line($listbuild(s.id, 6, " "_s.startTime, -21, s.status, -12, s.minAgeDays, 6, $fnumber(s.orphans, ","), 12, ..MB(s.bytes / 1048576), 12))
    }
}

/// Live: the streams in ^CacheStream and the classes that can store streams there
ClassMethod Streams(namespace As %String = {$namespace})
{
    Set result = ##class(isc.bytehunter.Streams).Shared(namespace)
    Write "^CacheStream of ", result.namespace, " in ", result.database
    Write:result.sharedWith.%Size() ", also seen by ", ..Join(result.sharedWith)
    Write !, $fnumber(result.streams, ","), " streams", $select(result.complete: "", 1: " or more (counting stopped after "_##class(isc.bytehunter.Streams).#TIMEOUT_" seconds)")
    Write ", ", ..MB(result.sizeMB), " MB before compression"
    Write:result.unknownSize " (", $fnumber(result.unknownSize, ","), " streams of unknown size)"
    Write !!, "Largest streams", !
    Do ..Line($listbuild("ID", -16, "MB", 14, "Chunks", 10))
    Set iter = result.largest.%GetIterator()
    While iter.%GetNext(, .s) {
        Do ..Line($listbuild(s.id, -16, ..MB(s.sizeMB), 14, s.chunks, 10))
    }
    Write !, "Classes that can store streams in ^CacheStream", !
    Do ..Line($listbuild("Class", -50, "Property", -24, "Why", -60))
    Set iter = result.classes.%GetIterator()
    While iter.%GetNext(, .c) {
        Set why = $select(c.kind="reference": "property of type %Stream.Object", 1: "stream location of the class")
        Set:c.subclasses why = why _ " (+" _ c.subclasses _ " subclasses)"
        Do ..Line($listbuild(c.className, -50, c.property, -24, why, -60))
    }
}

/// Pending IRIS BI changes in the ^OBJ.DSTIME a namespace sees, per class, counted live.
/// Classes without a cube, or that no longer exist, keep their entries forever.
ClassMethod DSTime(namespace As %String = {$namespace})
{
    Set result = ##class(isc.bytehunter.DSTime).Pending(namespace)
    Write "^OBJ.DSTIME of ", result.namespace, " in ", $select(result.databases.%Size(): ..Join(result.databases), 1: "a database on another server")
    Write:result.sharedWith.%Size() ", also seen by ", ..Join(result.sharedWith)
    Write !, $fnumber(result.total, ","), " pending changes", $select(result.complete: "", 1: " or more (counting stopped after "_##class(isc.bytehunter.DSTime).#TIMEOUT_" seconds)"), !!
    Do ..Line($listbuild("Class", -44, "Database", -16, "Pending", 12, "Inserts", 12, "Updates", 12, "Deletes", 12, " Cubes", -40))
    Set iter = result.classes.%GetIterator()
    While iter.%GetNext(, .c) {
        Set cubes = "", cubeIter = c.cubes.%GetIterator()
        While cubeIter.%GetNext(, .cube) {
            Set cubes = cubes _ $select(cubes="": "", 1: ", ") _ cube.namespace _ ":" _ cube.cube
        }
        Set:cubes="" cubes = $select(c.classExists: "none", 1: "none, class does not exist")
        Do ..Line($listbuild(c.className, -44, c.database, -16, $fnumber(c.pending, ","), 12, $fnumber(c.inserts, ","), 12, $fnumber(c.updates, ","), 12, $fnumber(c.deletes, ","), 12, " "_cubes, -40))
    }
}

/// List all snapshots
ClassMethod List()
{
    Do ..Line($listbuild("ID", -6, "Start", -20, "Status", -10, "Mode", -6, "File MB", 12, "Allocated MB", 14))
    Set iter = ##class(isc.bytehunter.Query).Snapshots().%GetIterator()
    While iter.%GetNext(, .s) {
        Do ..Line($listbuild(s.id, -6, s.startTime, -20, s.status, -10, s.mode, -6, ..MB(s.totalFileMB), 12, ..MB(s.totalAllocatedMB), 14))
    }
}

ClassMethod ShowInstance(id As %String, includeSystem As %Boolean, hide As %List) [ Private ]
{
    Write !, "Databases", $select(includeSystem: "", 1: " (system databases hidden)"), !
    Do ..Line($listbuild("Database", -20, "File MB", 12, "Free MB", 12, "Allocated MB", 14, "Globals", 9, "Streams MB", 12, " Namespaces", -40))
    Set iter = ##class(isc.bytehunter.Query).Databases(id).%GetIterator()
    While iter.%GetNext(, .db) {
        Continue:db.isSystem&&'includeSystem
        Set namespaces = ""
        Set nsIter = db.namespaces.%GetIterator()
        While nsIter.%GetNext(, .ns) {
            Set namespaces = namespaces _ $select(namespaces="": "", 1: ",") _ ns
        }
        Set note = $select(db.error'="": "  ! "_db.error, 1: "")
        // the stream folder: file streams, outside the database file
        Set streams = $select(db.streamFiles="": "", 1: ..MB(db.streamMB))
        Do ..Line($listbuild(db.name, -20, ..MB(db.sizeMB), 12, ..MB(db.freeMB), 12, ..MB(db.allocatedMB), 14, db.globalCount, 9, streams, 12, " "_namespaces_note, -40))
    }

    Write !, "Namespaces", ..Scope(includeSystem, hide), ", databases shared by namespaces count in each of them", !
    Do ..Line($listbuild("Namespace", -20, "Databases", 12, "Globals", 12, "Allocated MB", 14))
    Set iter = ##class(isc.bytehunter.Query).Namespaces(id, includeSystem, hide).%GetIterator()
    While iter.%GetNext(, .ns) {
        Do ..Line($listbuild(ns.namespace, -20, ns.databaseCount, 12, ns.globalCount, 12, ..MB(ns.allocatedMB), 14))
    }
}

ClassMethod ShowNamespace(id As %String, namespace As %String, includeSystem As %Boolean, top As %Integer, hide As %List) [ Private ]
{
    Set detail = ##class(isc.bytehunter.Query).Namespace(id, namespace, includeSystem, top, hide)
    If detail.databases.%Size() = 0 {
        Write "No data for namespace ", namespace, !
        Quit
    }
    Write !, "Namespace ", namespace, ..Scope(includeSystem, hide), !!
    Do ..Line($listbuild("Database", -20, "Roles", -24, "Globals", 9, "Allocated MB", 14, "File MB", 12, "Free MB", 12, "Shared", 8))
    Set iter = detail.databases.%GetIterator()
    While iter.%GetNext(, .db) {
        Do ..Line($listbuild(db.name, -20, db.roles, -24, db.globalCount, 9, ..MB(db.allocatedMB), 14, ..MB(db.sizeMB), 12, ..MB(db.freeMB), 12, $select(db.sharedWith: "+"_db.sharedWith, 1: ""), 8))
    }

    Write !, "Categories", !
    Do ..Line($listbuild("Category", -20, "Globals", 9, "Allocated MB", 14))
    Set iter = detail.categories.%GetIterator()
    While iter.%GetNext(, .c) {
        Do ..Line($listbuild(c.category, -20, c.globalCount, 9, ..MB(c.allocatedMB), 14))
    }

    Write !, "Largest globals", !
    Do ..PrintGlobals(detail.globals)
}

ClassMethod PrintGlobals(globals As %DynamicArray) [ Private ]
{
    Do ..Line($listbuild("Global", -36, "Database", -16, "Allocated MB", 14, "Used MB", 12, " Category", -18, "Class", -60))
    Set iter = globals.%GetIterator()
    While iter.%GetNext(, .g) {
        Set class = $select(g.sharedStream: "(shared stream storage)", 1: g.className _ $select(g.classCount>1: " (+"_(g.classCount - 1)_")", 1: ""))
        Set name = "^" _ g.global _ $select(g.subscriptMapped: " [SLM]", 1: "")
        Do ..Line($listbuild(name, -36, g.database, -16, ..MB(g.allocatedMB), 14, ..MB(g.usedMB), 12, " "_g.category, -18, class, -60))
    }
}

/// " (system databases hidden, excluding Interoperability)": what the figures leave out
ClassMethod Scope(includeSystem As %Boolean, hide As %List) As %String [ Private ]
{
    Set parts = $select(includeSystem: "", 1: $listbuild("system databases hidden"))
    Set:hide'="" parts = parts _ $listbuild("excluding " _ $listtostring(hide, " and "))
    Quit $select(parts="": "", 1: " (" _ $listtostring(parts, ", ") _ ")")
}

/// "Interop, HS" -> $lb("Interoperability", "HealthShare")
ClassMethod HideList(hide As %String) As %List [ Private ]
{
    Set list = ""
    For i = 1:1:$length(hide, ",") {
        Set category = $zstrip($piece(hide, ",", i), "<>W")
        Continue:category=""
        Set upper = $zconvert(category, "U")
        If (upper="INTEROP") || (upper="INTEROPERABILITY") {
            Set category = ##class(isc.bytehunter.Categorizer).#INTEROPERABILITY
        }
        If (upper="HS") || (upper="HEALTHSHARE") {
            Set category = ##class(isc.bytehunter.Categorizer).#HEALTHSHARE
        }
        Set list = list _ $listbuild(category)
    }
    Quit list
}

ClassMethod Join(array As %DynamicArray) As %String [ Private ]
{
    Set text = "", iter = array.%GetIterator()
    While iter.%GetNext(, .value) {
        Set text = text _ $select(text="": "", 1: ", ") _ value
    }
    Quit text
}

ClassMethod Header(id As %String) [ Private ]
{
    Set s = ##class(isc.bytehunter.Query).Snapshot(id)
    Write "Snapshot ", id, "  ", s.startTime, "  mode ", s.mode, "  ", s.status
    Write "  |  ", s.databaseCount, " databases, ", ..MB(s.totalFileMB), " MB on disk, ", ..MB(s.totalFreeMB), " MB free", !
}

ClassMethod SnapshotId(snapshotId As %String) As %String [ Private ]
{
    Set id = $select(snapshotId'="": snapshotId, 1: ##class(isc.bytehunter.data.Snapshot).LatestId())
    If id = "" {
        Write "No completed snapshot yet, run do ##class(isc.bytehunter.Report).Scan()", !
    } ElseIf '##class(isc.bytehunter.data.Snapshot).%ExistsId(id) {
        Write "Snapshot ", id, " does not exist", !
        Set id = ""
    }
    Quit id
}

/// Write a row from $lb(value, width, value, width, ...).
/// Numbers are right aligned, a negative width left aligns the column.
ClassMethod Line(columns As %List) [ Private ]
{
    Set ptr = 0, x = 0
    While $listnext(columns, ptr, value) && $listnext(columns, ptr, width) {
        Set size = $zabs(width) - 1
        If width < 0 {
            Write ?x, $extract(value, 1, size)
        } Else {
            Write ?x, $justify($extract(value, 1, size), size)
        }
        Set x = x + $zabs(width)
    }
    Write !
}

ClassMethod MB(value As %String) As %String [ Private ]
{
    Quit:value="" ""
    Quit $fnumber(value, ",", $select(value<10: 3, value<1000: 1, 1: 0))
}

ClassMethod Delta(value As %String) As %String [ Private ]
{
    Quit:+value=0 "0"
    Quit $select(value>0: "+", 1: "-") _ ..MB($zabs(value))
}

}
