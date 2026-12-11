/// Deleting orphans (orphans.Cleaner), on a namespace whose orphans are known. Two real snapshots, the first
/// moved to just before the cutoff, then an orphan scan with the deleted-classes and dstime analyzers:
/// <ul>
/// <li>BHCln.Gone (DSTIME = AUTO): deleted, data kept: its globals (high) and its ^OBJ.DSTIME entries (high).</li>
/// <li>BHCln.Changed: deleted; a test writes to its data global after the scan, so nothing of it may go.</li>
/// <li>BHCln.NoCube (DSTIME = AUTO): exists, no cube (medium). A test adds a cube after the scan.</li>
/// <li>BHCln.Moved: its storage moved, the old globals stay (low confidence: never deleted).</li>
/// </ul>
Class isc.bytehunter.tests.Cleanup Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHCLEAN";

Parameter DATADB = "BHCLEANDATA";

Property ScanId As %String;

Property Snapshots As %String;

/// Settings before the tests, put back after
Property Saved As %String [ MultiDimensional ];

Method OnBeforeAllTests() As %Status
{
    Set sc = $$$OK
    Try {
        For name = "CleanupEnabled", "CleanupExportFolder" {
            Set ..Saved(name) = $get(^isc.bytehunter.Config(name)), ..Saved(name, "set") = $data(^isc.bytehunter.Config(name))
        }
        $$$ThrowOnError(..CreateNamespace())
        $$$ThrowOnError(..CreateData())
        $$$ThrowOnError(##class(isc.bytehunter.API).Scan(.old, {"wait": 1}))
        Set now = $horolog, days = now - 31, seconds = $piece(now, ",", 2) \ 1 - 600
        Set:seconds<0 days = days - 1, seconds = seconds + 86400
        Set time = $zdatetime(days _ "," _ seconds, 3)
        &sql(UPDATE isc_bytehunter_data.Snapshot SET StartTime = :time, EndTime = :time WHERE ID = :old)
        $$$ThrowOnError(##class(isc.bytehunter.API).Scan(.new, {"wait": 1}))
        Set ..Snapshots = old _ "," _ new
        $$$ThrowOnError(##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "analyzers": ["deleted-classes", "dstime"], "wait": 1}))
        Set ..ScanId = id
        $$$ThrowOnError(##class(isc.bytehunter.Config).Set("CleanupEnabled", 1))
        $$$ThrowOnError(##class(isc.bytehunter.Config).Set("CleanupExportFolder", ..Folder("exports")))
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

Method OnAfterAllTests() As %Status
{
    If ..ScanId '= "" {
        Set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM isc_bytehunter_data.Deletion WHERE Scan = ?", ..ScanId)
        While rs.%Next() {
            Do ##class(isc.bytehunter.data.Deletion).%DeleteId(rs.ID)
        }
        Do ##class(isc.bytehunter.data.OrphanScan).%DeleteId(..ScanId)
    }
    For i = 1:1:$length(..Snapshots, ",") {
        Do:$piece(..Snapshots, ",", i)'="" ##class(isc.bytehunter.data.Snapshot).%DeleteId($piece(..Snapshots, ",", i))
    }
    Set db = ..#DATADB
    &sql(DELETE FROM isc_bytehunter_data.CounterHistory WHERE Database = :db)
    For name = "CleanupEnabled", "CleanupExportFolder" {
        If ..Saved(name, "set") {
            Set ^isc.bytehunter.Config(name) = ..Saved(name)
        } Else {
            Kill ^isc.bytehunter.Config(name)
        }
    }
    Quit ..DropNamespace()
}

/// Off unless CleanupEnabled is 1, even for a check
Method TestSwitchedOff()
{
    Do ##class(isc.bytehunter.Config).Set("CleanupEnabled", 0)
    Set sc = ##class(isc.bytehunter.API).DeleteOrphans(.id, ..FindingId("deleted-class", "BHCln.Gone"), {"checkOnly": 1})
    Do ##class(isc.bytehunter.Config).Set("CleanupEnabled", 1)
    Do $$$AssertStatusNotOK(sc, "refused while switched off")
    Do $$$AssertTrue($system.Status.GetErrorText(sc) [ "switched off", $system.Status.GetErrorText(sc))
    Do $$$AssertTrue(##class(isc.bytehunter.API).CanDelete(), "switched on, and _SYSTEM has the right")
}

/// Switching Byte Killer on needs the right and the typed "yes"; switching off needs neither confirmation
Method TestSwitch()
{
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).SwitchCleanup(0), "off")
    Do $$$AssertNotTrue(##class(isc.bytehunter.orphans.Cleaner).Enabled())
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).SwitchCleanup(1), "on without confirmation")
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).SwitchCleanup(1, {"confirm": "sure"}), "on without ""yes""")
    Do $$$AssertNotTrue(##class(isc.bytehunter.orphans.Cleaner).Enabled(), "still off")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).SwitchCleanup(1, {"confirm": "yes"}), "on")
    Do $$$AssertTrue(##class(isc.bytehunter.orphans.Cleaner).Enabled())
}

/// Deleting needs the typed "yes"
Method TestConfirm()
{
    Set finding = ..FindingId("deleted-class", "BHCln.Gone")
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding, {}), "no confirmation")
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding, {"confirm": "Yes please"}), "not ""yes""")
}

/// Low confidence findings are never deleted
Method TestLowConfidence()
{
    Set finding = ..FindingId("old-storage", "BHCln.Moved")
    Do $$$AssertTrue(finding'="", "finding for the old storage of BHCln.Moved")
    Set sc = ##class(isc.bytehunter.API).DeleteOrphans(.id, finding, {"confirm": "yes"})
    Do $$$AssertStatusNotOK(sc, "refused")
    Do $$$AssertTrue($system.Status.GetErrorText(sc) [ "high or medium", $system.Status.GetErrorText(sc))
}

/// A check deletes nothing and says what would go
Method TestCheckOnly()
{
    Set finding = ..FindingId("deleted-class", "BHCln.Gone")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding, {"checkOnly": 1}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertTrue(deletion.checkOnly)
    Do $$$AssertEquals(deletion.deleted + deletion.skipped, 2)
    Do $$$AssertTrue($data(^|..#NAMESPACE|BHCln.GoneD)>0, "nothing deleted")
}

/// Delete the globals of a deleted class with an export each, then put them back from the exports
Method TestDeleteAndRestoreGlobals()
{
    Set finding = ..FindingId("deleted-class", "BHCln.Gone")
    Set before = ..Checksum("BHCln.GoneD,BHCln.GoneI")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding, {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertEquals(deletion.deleted, 2)
    Do $$$AssertEquals(deletion.skipped, 0)
    Do $$$AssertEquals(deletion.user, $username)
    Do $$$AssertNotTrue($data(^|..#NAMESPACE|BHCln.GoneD), "^BHCln.GoneD deleted")
    Do $$$AssertNotTrue($data(^|..#NAMESPACE|BHCln.GoneI), "^BHCln.GoneI deleted")
    // one export per global, in the export folder
    Set keys = ##class(isc.bytehunter.data.Deletion).#KEYS, key = "", files = 0
    For {
        Set key = $order(@keys@(id, key), 1, info)
        Quit:key=""
        Set:($list(info, 1)="deleted")&&##class(%File).Exists($listget(info, 3)) files = files + 1
    }
    Do $$$AssertEquals(files, 2, "two exports")
    // the finding shows it, and cannot be deleted again
    Set shown = ..Finding("deleted-class", "BHCln.Gone")
    Do $$$AssertEquals(shown.deletion.id, id)
    Do $$$AssertNotTrue(shown.deletable)
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).DeleteOrphans(.again, finding, {"confirm": "yes"}), "deleted already")
    // written to the IRIS audit log, when auditing is on (the row itself shows in %SYS.Audit only once
    // IRIS writes its audit buffer, sometimes more than 30 seconds later, so that is not waited for)
    Do:..AuditingOn() $$$AssertTrue(deletion.audited, "audit event written for deletion "_id)
    // and back
    // a plain 1, not the "1 " of two appended OK statuses: callers compare it to 1
    Do $$$AssertEquals(##class(isc.bytehunter.API).RestoreDeletion(id), 1, "restore returns 1")
    Do $$$AssertEquals(..Checksum("BHCln.GoneD,BHCln.GoneI"), before, "restored as it was")
    // marked restored: the finding can be checked and deleted again, and restoring twice is refused
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "restored")
    Do $$$AssertEquals(deletion.restoredBy, $username)
    Do $$$AssertTrue(..Finding("deleted-class", "BHCln.Gone").deletable, "deletable again")
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).RestoreDeletion(id), "restored already")
}

/// The data global came back with other data (the class created again) before the restore: nothing of the
/// class is put back, not its data global and not its index global either. Once it holds what the export
/// holds, the restore puts back the rest.
Method TestRestoreRecreatedGlobal()
{
    Set finding = ..FindingId("deleted-class", "BHCln.Gone")
    Set before = ..Checksum("BHCln.GoneD,BHCln.GoneI")
    Merge old = ^|..#NAMESPACE|BHCln.GoneD
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding, {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.deleted, 2, deletion.message)
    Quit:deletion.deleted'=2
    // created again, with new objects and its own ID counter
    Set ^|..#NAMESPACE|BHCln.GoneD = 1, ^|..#NAMESPACE|BHCln.GoneD(1) = $listbuild("", "new")
    Set sc = ##class(isc.bytehunter.API).RestoreDeletion(id)
    Do $$$AssertStatusNotOK(sc, "refused")
    Set text = $system.Status.GetErrorText(sc)
    Do $$$AssertTrue((text [ "Nothing was restored") && (text [ "with other data"), text)
    Do $$$AssertEquals(^|..#NAMESPACE|BHCln.GoneD, 1, "its ID counter kept")
    Do $$$AssertEquals($list(^|..#NAMESPACE|BHCln.GoneD(1), 2), "new", "its object kept")
    Do $$$AssertNotTrue($data(^|..#NAMESPACE|BHCln.GoneI), "the index global not put back either: its entries are for the old objects")
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertNotEquals(deletion.status, "restored")
    Do $$$AssertTrue(deletion.message [ "nothing was put back", deletion.message)
    Set temp = "^|""^^" _ ##class(isc.bytehunter.orphans.Analyzer).TempDirectory() _ """|BHCln.GoneD"
    Do $$$AssertNotTrue($data(@temp), "nothing left in IRISTEMP")
    // the same as in the export: restored, the index global's file skipped
    Kill ^|..#NAMESPACE|BHCln.GoneD
    Merge ^|..#NAMESPACE|BHCln.GoneD = old
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id), "tried again")
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).status, "restored")
    Do $$$AssertEquals(..Checksum("BHCln.GoneD,BHCln.GoneI"), before, "as it was")
    Do $$$AssertNotTrue($data(@temp), "nothing left in IRISTEMP")
}

/// A restore puts back the data global but not the index global (its export cannot be read); then the data
/// changes. Tried again, the old index must not come back next to the changed data: refused, until the data is
/// as the export has it again.
Method TestRestoreAgainAfterChange()
{
    Set finding = ..FindingId("deleted-class", "BHCln.Gone")
    Set before = ..Checksum("BHCln.GoneD,BHCln.GoneI")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding, {"confirm": "yes"}))
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).deleted, 2)
    Set index = $listget($get(^isc.bytehunter.Deleted(id, "^BHCln.GoneI")), 3)
    Do $$$AssertTrue(##class(%File).Exists(index), "the index global's export: "_index)
    Quit:'##class(%File).Exists(index)
    // the first try: the index export cannot be read
    Do ##class(%File).Rename(index, index_".hidden")
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).RestoreDeletion(id), "failed in part")
    Do $$$AssertTrue($data(^|..#NAMESPACE|BHCln.GoneD), "the data global back")
    Do $$$AssertNotTrue($data(^|..#NAMESPACE|BHCln.GoneI), "the index global not")
    Do ##class(%File).Rename(index_".hidden", index)
    // the data changes before the second try
    Set ^|..#NAMESPACE|BHCln.GoneD("bh-changed") = 1
    Set sc = ##class(isc.bytehunter.API).RestoreDeletion(id)
    Do $$$AssertStatusNotOK(sc, "refused")
    Do $$$AssertTrue($system.Status.GetErrorText(sc) [ "Nothing was restored", $system.Status.GetErrorText(sc))
    Do $$$AssertNotTrue($data(^|..#NAMESPACE|BHCln.GoneI), "the old index not put back next to the changed data")
    // as the export has it again: the rest comes back
    Kill ^|..#NAMESPACE|BHCln.GoneD("bh-changed")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id), "tried again")
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).status, "restored")
    Do $$$AssertEquals(..Checksum("BHCln.GoneD,BHCln.GoneI"), before, "as it was")
}

/// A restore puts back the data global but not the index global; then the data global is gone again (deleted
/// from a newer scan's finding, say). Tried again, both come back: nothing an earlier try did is taken for granted.
Method TestRestoreAgainAfterGone()
{
    Set finding = ..FindingId("deleted-class", "BHCln.Gone")
    Set before = ..Checksum("BHCln.GoneD,BHCln.GoneI")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding, {"confirm": "yes"}))
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).deleted, 2)
    Set index = $listget($get(^isc.bytehunter.Deleted(id, "^BHCln.GoneI")), 3)
    Do $$$AssertTrue(##class(%File).Exists(index), "the index global's export: "_index)
    Quit:'##class(%File).Exists(index)
    Do ##class(%File).Rename(index, index_".hidden")
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).RestoreDeletion(id), "failed in part")
    Do $$$AssertTrue($data(^|..#NAMESPACE|BHCln.GoneD), "the data global back")
    Do ##class(%File).Rename(index_".hidden", index)
    // gone again before the second try
    Kill ^|..#NAMESPACE|BHCln.GoneD
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id), "tried again")
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).status, "restored")
    Do $$$AssertTrue($data(^|..#NAMESPACE|BHCln.GoneD), "the data global back again")
    Do $$$AssertEquals(..Checksum("BHCln.GoneD,BHCln.GoneI"), before, "as it was")
}

/// A deletion whose process is gone stays "running" no longer: it shows as failed, and can be restored.
/// One queued just now is left alone.
Method TestStaleDeletion()
{
    Job ##class(isc.bytehunter.tests.Cleanup).Noop()::5
    Set pid = $zchild
    For i = 1:1:50 {
        Quit:'$data(^$JOB(pid))
        Hang 0.1
    }
    Set finding = ..FindingId("deleted-class", "BHCln.Gone")
    Set stale = ##class(isc.bytehunter.data.Deletion).%New()
    Set stale.Finding = finding, stale.Status = "running", stale.JobId = pid, stale.CheckOnly = 1
    Do $$$AssertStatusOK(stale.%Save())
    Set queued = ##class(isc.bytehunter.data.Deletion).%New()
    Set queued.Finding = finding, queued.CheckOnly = 1
    Do $$$AssertStatusOK(queued.%Save())
    Set shown = ##class(isc.bytehunter.API).GetDeletion(stale.%Id())
    Do $$$AssertEquals(shown.status, "failed", "its process is gone")
    Do $$$AssertTrue(shown.message [ "process ended", shown.message)
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(queued.%Id()).status, "queued", "queued just now: left alone")
    Do ##class(isc.bytehunter.data.Deletion).%DeleteId(stale.%Id())
    Do ##class(isc.bytehunter.data.Deletion).%DeleteId(queued.%Id())
}

ClassMethod Noop()
{
}

/// A candidate recorded as "deleting" (the process ended right after it went) is put back too
Method TestRestoreDeleting()
{
    Set finding = ..FindingId("deleted-class", "BHCln.Gone")
    Set before = ..Checksum("BHCln.GoneD,BHCln.GoneI")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding, {"confirm": "yes"}))
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).deleted, 2)
    Set $list(^isc.bytehunter.Deleted(id, "^BHCln.GoneI"), 1) = "deleting"
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
    Do $$$AssertEquals(..Checksum("BHCln.GoneD,BHCln.GoneI"), before, "both back")
}

/// The daily purge keeps the record of a deletion whose exports cannot be deleted, so they are not left
/// behind unknown; once they can, both go
Method TestPurgeKeepsRecord()
{
    If $zversion(1) = 2 {
        Do $$$LogMessage("Skipped on Windows: the test makes the export folder read-only with chmod")
        Quit
    }
    Set finding = ..FindingId("deleted-class", "BHCln.Gone")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding, {"confirm": "yes"}))
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
    // far enough back that no other deletion on this instance is that old
    &sql(UPDATE isc_bytehunter_data.Deletion SET StartTime = '2000-01-01 00:00:00' WHERE ID = :id)
    Set folder = ##class(isc.bytehunter.data.Deletion).ExportFolderGetStored(id)
    Do $zf(-100, "", "chmod", "a-w", folder)
    Do ##class(isc.bytehunter.data.Deletion).Purge(9000)
    Do $zf(-100, "", "chmod", "u+w", folder)
    Do $$$AssertTrue(##class(isc.bytehunter.data.Deletion).%ExistsId(id), "kept: its exports could not be deleted")
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).exportsRemoved, "", "its exports are still there")
    Do ##class(isc.bytehunter.data.Deletion).Purge(9000)
    Do $$$AssertNotTrue(##class(isc.bytehunter.data.Deletion).%ExistsId(id), "gone, with its exports")
}

/// Something wrote to the data global after the scan: none of the class's globals go
Method TestChangedSkipped()
{
    Set ref = "^|""" _ ..#NAMESPACE _ """|BHCln.ChangedD"
    For i = 100:1:140 {
        Set @ref@(i) = $listbuild("", $translate($justify("", 3000), " ", "x"))
    }
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, ..FindingId("deleted-class", "BHCln.Changed"), {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertEquals(deletion.deleted, 0)
    Do $$$AssertEquals(deletion.skipped, 2, "data and index global skipped")
    Do $$$AssertTrue(deletion.skippedKeys.%Get(0).reason [ "changed since the scan", deletion.skippedKeys.%Get(0).reason)
    Do $$$AssertTrue($data(@ref)>0, "still there")
}

/// The ^OBJ.DSTIME entries of the deleted class, exported through the staging global and put back
Method TestDSTimeDeleteAndRestore()
{
    Set ref = "^|""" _ ..#NAMESPACE _ """|OBJ.DSTIME(""BHCln.Gone"")"
    Set before = ..Count(ref)
    Do $$$AssertTrue(before>0, "entries: "_before)
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, ..FindingId("dstime-deleted-class", "BHCln.Gone"), {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertEquals(deletion.deleted, 1)
    Do $$$AssertNotTrue($data(@ref), "entries deleted")
    Do $$$AssertNotTrue($data(@##class(isc.bytehunter.orphans.Analyzer).Staging())||$data(@##class(isc.bytehunter.orphans.Analyzer).Staging(1))||$data(^isc.bytehunter.Export), "staging globals empty again")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
    Do $$$AssertEquals(..Count(ref), before, "entries back")
}

/// A cube based on the class after the scan: its entries are processed now, so they stay
Method TestCubeNow()
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE, nl = $char(13, 10)
    Set text = "Class BHCln.Cube Extends %DeepSee.CubeDefinition [ DependsOn = BHCln.NoCube ]"_nl_"{"_nl
        _ "XData Cube [ XMLNamespace = ""http://www.intersystems.com/deepsee"" ]"_nl_"{"_nl
        _ "<cube xmlns=""http://www.intersystems.com/deepsee"" name=""BHClnCube"" sourceClass=""BHCln.NoCube"">"_nl
        _ "<dimension name=""NameD"" hasAll=""false""><hierarchy name=""H1""><level name=""Name"" sourceProperty=""Name""/></hierarchy></dimension>"_nl
        _ "</cube>"_nl_"}"_nl_"}"
    Do $$$AssertStatusOK(..Compile("BHCln.Cube", text))
    Set $Namespace = "BYTEHUNTER"
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, ..FindingId("dstime-no-cube", "BHCln.NoCube"), {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertEquals(deletion.skipped, 1)
    Do $$$AssertTrue(deletion.skippedKeys.%Get(0).reason [ "is based on it now", deletion.skippedKeys.%Get(0).reason)
    Do $$$AssertTrue($data(^|..#NAMESPACE|OBJ.DSTIME("BHCln.NoCube"))>0, "entries stay")
}

/// In a background job, like the dashboard
Method TestBackground()
{
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, ..FindingId("deleted-class", "BHCln.Changed"), {"checkOnly": 1, "wait": 0}))
    For i = 1:1:100 {
        Set deletion = ##class(isc.bytehunter.API).GetDeletion(id), status = deletion.status
        Quit:(status'="queued")&&(status'="running")
        Hang 0.1
    }
    Do $$$AssertEquals(status, "completed", deletion.message)
}

Method FindingId(kind As %String, target As %String) As %String [ Private ]
{
    Set finding = ..Finding(kind, target)
    Quit $select($isobject(finding): finding.id, 1: "")
}

Method Finding(kind As %String, target As %String) As %DynamicObject [ Private ]
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Return:(finding.kind=kind)&&(finding.target=target) finding
    }
    Quit ""
}

/// Every node and value of the globals (comma separated) in the test namespace
Method Checksum(globals As %String) As %String [ Private ]
{
    Set crc = 0
    For i = 1:1:$length(globals, ",") {
        Set ref = "^|""" _ ..#NAMESPACE _ """|" _ $piece(globals, ",", i)
        Set crc = $zcrc(crc _ $get(@ref), 7)
        For {
            Set ref = $query(@ref)
            Quit:ref=""
            Set crc = $zcrc(crc _ ref _ $get(@ref), 7)
        }
    }
    Quit crc
}

/// Number of data nodes under a reference
ClassMethod Count(ref As %String) As %Integer [ Private ]
{
    Set count = 0, node = ref, depth = $qlength(ref)
    For {
        Set node = $query(@node)
        Quit:(node="")||($qsubscript(node, depth)'=$qsubscript(ref, depth))
        Set count = count + 1
    }
    Quit count
}

ClassMethod AuditingOn() As %Boolean [ Private ]
{
    New $Namespace
    Set $Namespace = "%SYS"
    Quit ##class(Security.System).%OpenId("SYSTEM").AuditEnabled
}

/// A folder in the test database's folder
Method Folder(name As %String) As %String [ Private ]
{
    Set dir = ##class(%File).NormalizeDirectory($zconvert(..#DATADB, "L"), $system.Util.ManagerDirectory())
    Quit ##class(%File).NormalizeDirectory(name, dir)
}

Method CreateData() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set sc = $$$OK, nl = $char(13, 10)
    Try {
        For class = "BHCln.Gone", "BHCln.Changed", "BHCln.NoCube", "BHCln.Moved" {
            Set dstime = $select((class="BHCln.Gone")||(class="BHCln.NoCube"): "Parameter DSTIME = ""AUTO"";"_nl, 1: "")
            Set text = "Class "_class_" Extends %Persistent"_nl_"{"_nl_dstime_"Property Name As %String;"_nl_"Index NameIdx On Name;"_nl_"}"
            $$$ThrowOnError(..Compile(class, text))
            For i = 1:1:3 {
                Set object = $classmethod(class, "%New")
                Set object.Name = class _ " " _ i
                $$$ThrowOnError(object.%Save())
            }
        }
        $$$ThrowOnError($system.OBJ.Delete("BHCln.Gone,BHCln.Changed", "-d"))
        // move BHCln.Moved to new globals; its old data stays behind
        Set storage = ##class(%Dictionary.StorageDefinition).%OpenId("BHCln.Moved||Default")
        Set storage.DataLocation = "^BHCln.MovedNewD", storage.IdLocation = "^BHCln.MovedNewD"
        Set storage.IndexLocation = "^BHCln.MovedNewI", storage.StreamLocation = "^BHCln.MovedNewS"
        $$$ThrowOnError(storage.%Save())
        $$$ThrowOnError($system.OBJ.Compile("BHCln.Moved", "ck-d"))
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

ClassMethod Compile(class As %String, text As %String) As %Status [ Private ]
{
    Set sc = ##class(%Compiler.UDL.TextServices).SetTextFromString(, class_".cls", text)
    Quit:$$$ISERR(sc) sc
    Quit $system.OBJ.Compile(class, "ck-d")
}

Method CreateNamespace() As %Status [ Private ]
{
    Do ..DropNamespace()
    New $Namespace
    Set $Namespace = "%SYS"
    Set sc = $$$OK
    Try {
        Set dir = ##class(%File).NormalizeDirectory($zconvert(..#DATADB, "L"), $system.Util.ManagerDirectory())
        $$$ThrowOnError(##class(%File).CreateDirectoryChain(dir) || $$$ERROR($$$GeneralError, "Cannot create "_dir))
        $$$ThrowOnError(##class(SYS.Database).CreateDatabase(dir))
        Kill props
        Set props("Directory") = dir
        $$$ThrowOnError(##class(Config.Databases).Create(..#DATADB, .props))
        Kill props
        Set props("Globals") = ..#DATADB
        Set props("Routines") = ..#DATADB
        $$$ThrowOnError(##class(Config.Namespaces).Create(..#NAMESPACE, .props))
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

Method DropNamespace() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = "%SYS"
    Do:##class(Config.Namespaces).Exists(..#NAMESPACE) ##class(Config.Namespaces).Delete(..#NAMESPACE)
    If ##class(Config.Databases).Get(..#DATADB, .props) {
        Set dir = props("Directory")
        Do ##class(Config.Databases).Delete(..#DATADB)
        Do ##class(SYS.Database).DismountDatabase(dir)
        Do ##class(SYS.Database).DeleteDatabase(dir)
        Do ##class(%File).RemoveDirectoryTree(dir)
    }
    Quit $$$OK
}

}
