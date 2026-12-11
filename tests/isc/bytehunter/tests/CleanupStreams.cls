/// Deleting global streams nothing refers to (Byte Killer step 3), on an interop namespace whose orphans are
/// known. The counter history says every stream so far existed 40 days ago; the minimum age is 31 days.
/// <ul>
/// <li>BHClnS.Doc 1-5, each with a stream in ^BHClnS.DocS. The data of 1, 2 and 3 is killed: their streams
/// are orphans. After the scan, stream 2 grows (in use) and document 3 comes back: both must stay.</li>
/// <li>^CacheStream: two streams saved on their own, orphans.</li>
/// <li>BHClnS.Body: a message body without a header, with a stream: that stream is an orphan-body-stream,
/// which goes with the body, never on its own.</li>
/// </ul>
Class isc.bytehunter.tests.CleanupStreams Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHCLNS";

Parameter DATADB = "BHCLNSDATA";

Property ScanId As %String;

/// IDs by role
Property Ids As %String [ MultiDimensional ];

/// Settings before the tests, put back after
Property Saved As %String [ MultiDimensional ];

Method OnBeforeAllTests() As %Status
{
    Set sc = $$$OK
    Try {
        For name = "CleanupEnabled", "CleanupExportFolder", "CleanupExportMinFreeMB" {
            Set ..Saved(name) = $get(^isc.bytehunter.Config(name)), ..Saved(name, "set") = $data(^isc.bytehunter.Config(name))
        }
        $$$ThrowOnError(..CreateNamespace())
        $$$ThrowOnError(..CreateData())
        Set db = ..#DATADB, time = $zdatetime($horolog - 40, 3), location = ""
        For {
            Set location = $order(..Ids("counter", location), 1, value)
            Quit:location=""
            &sql(INSERT INTO isc_bytehunter_data.CounterHistory (Database, Location, Kind, ReadAt, Value) VALUES (:db, :location, 'stream', :time, :value))
            $$$ThrowOnError($select(SQLCODE=0: $$$OK, 1: $$$ERROR($$$SQLError, SQLCODE, $get(%msg))))
        }
        $$$ThrowOnError(##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "analyzers": ["interop", "global-streams"], "wait": 1}))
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
    Set db = ..#DATADB
    &sql(DELETE FROM isc_bytehunter_data.CounterHistory WHERE Database = :db)
    For name = "CleanupEnabled", "CleanupExportFolder", "CleanupExportMinFreeMB" {
        If ..Saved(name, "set") {
            Set ^isc.bytehunter.Config(name) = ..Saved(name)
        } Else {
            Kill ^isc.bytehunter.Config(name)
        }
    }
    Quit ..DropNamespace()
}

Method TestBeforeDeleting()
{
    Set finding = ..Finding("unreferenced-stream", "^BHClnS.DocS")
    Do $$$AssertTrue($isobject(finding), "finding for ^BHClnS.DocS")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 3)
    Do $$$AssertTrue(finding.deletable, "deletable: "_finding.notDeletable)
}

/// The streams of orphaned bodies go with the bodies, never on their own
Method TestBodyStreamsRefused()
{
    Set finding = ..Finding("orphan-body-stream", "^Ens.MessageBodyS")
    Do $$$AssertTrue($isobject(finding), "orphan-body-stream finding")
    Quit:'$isobject(finding)
    Do $$$AssertNotTrue(finding.deletable)
    Do $$$AssertTrue(finding.notDeletable [ "delete the bodies", finding.notDeletable)
}

/// Stream 1 goes; stream 2 grew and document 3 came back since the scan, so those stay. Then put back.
Method TestDeleteAndRestore()
{
    Set finding = ..Finding("unreferenced-stream", "^BHClnS.DocS")
    Quit:'$isobject(finding)
    // since the scan: stream 2 grows, document 3 comes back
    Set ^|..#NAMESPACE|BHClnS.DocS(..Ids("stream", 2), 99) = "more"
    Set ^|..#NAMESPACE|BHClnS.DocD(..Ids("doc", 3)) = ..Ids("data", 3)
    Set before = ..Checksum("BHClnS.DocS")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding.id, {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertEquals(deletion.deleted, 1)
    Do $$$AssertEquals(deletion.skipped, 2)
    Do $$$AssertTrue($listget(^isc.bytehunter.Deleted(id, ..Ids("stream", 2)), 3) [ "size changed", "stream 2 kept: it grew")
    Do $$$AssertTrue($listget(^isc.bytehunter.Deleted(id, ..Ids("stream", 3)), 3) [ "refers to it", "stream 3 kept: document 3 is back")
    Do $$$AssertNotTrue($data(^|..#NAMESPACE|BHClnS.DocS(..Ids("stream", 1))), "stream 1 deleted")
    For i = 2, 3, 4, 5 {
        Do $$$AssertTrue($data(^|..#NAMESPACE|BHClnS.DocS(..Ids("stream", i))), "stream "_i_" still there")
    }
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
    Do $$$AssertEquals(..Checksum("BHClnS.DocS"), before, "back as it was")
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).status, "restored")
}

/// Streams saved on their own in ^CacheStream (medium confidence)
Method TestCacheStream()
{
    Set finding = ..Finding("unreferenced-stream", "^CacheStream")
    Do $$$AssertTrue($isobject(finding), "finding for ^CacheStream")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 2)
    Do $$$AssertEquals(finding.confidence, "medium")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding.id, {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.deleted, 2, deletion.message)
    For i = 1, 2 {
        Do $$$AssertNotTrue($data(^|..#NAMESPACE|CacheStream(..Ids("lone", i))), "lone stream "_i_" deleted")
    }
    Do $$$AssertTrue($data(^|..#NAMESPACE|Ens.MessageBodyS), "the body's stream is not in ^CacheStream and stays")
    // its export: measured, then deleted by hand; then it can no longer be restored
    Do $$$AssertTrue(deletion.exportBytes > 0, "export size recorded: "_deletion.exportBytes)
    Set file = $listget(^isc.bytehunter.Deleted(id, ..Ids("lone", 1)), 3)
    Do $$$AssertTrue(##class(%File).Exists(file), "export file "_file)
    Set before = ##class(isc.bytehunter.API).ExportInfo().exportsMB
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteExports(id))
    Do $$$AssertNotTrue(##class(%File).Exists(file), "export file deleted")
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertTrue(deletion.exportsRemoved '= "", "marked")
    Do $$$AssertEquals(deletion.exportsRemovedBy, $username)
    Do $$$AssertTrue(##class(isc.bytehunter.API).ExportInfo().exportsMB < before, "no longer counted")
    Set sc = ##class(isc.bytehunter.API).RestoreDeletion(id)
    Do $$$AssertStatusNotOK(sc, "nothing to restore from")
    Do $$$AssertTrue($system.Status.GetErrorText(sc) [ "were deleted", $system.Status.GetErrorText(sc))
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).DeleteExports(id), "deleted already")
}

/// A deletion started from another scan's finding marks this scan's finding too, and the stream of a deleted body
/// shows as gone with it in both scans; after a restore neither counts
Method TestDeletedElsewhere()
{
    $$$ThrowOnError(##class(isc.bytehunter.API).OrphanScan(.other, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "analyzers": ["interop", "global-streams"], "wait": 1}))
    Set body = ..FindingIn(other, "body-without-header", "BHClnS.Body")
    Do $$$AssertTrue($isobject(body), "the body finding of the second scan")
    If $isobject(body) {
        Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, body.id, {"confirm": "yes"}))
        Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).deleted, 1, "the body deleted")
        // the first scan: its own body finding, deleted by the second scan's deletion
        Set mine = ..Finding("body-without-header", "BHClnS.Body")
        Do $$$AssertEquals(mine.deletion, "", "no deletion of its own")
        Do $$$AssertEquals($select(mine.deletedElsewhere'="": mine.deletedElsewhere.how, 1: ""), "deletion")
        Do $$$AssertEquals($select(mine.deletedElsewhere'="": mine.deletedElsewhere.deleted, 1: ""), 1)
        // the body's stream, in both scans: gone with the body
        For scan = ..ScanId, other {
            Set stream = ..FindingIn(scan, "orphan-body-stream", "^Ens.MessageBodyS")
            Do $$$AssertEquals($select($isobject(stream)&&(stream.deletedElsewhere'=""): stream.deletedElsewhere.how, 1: ""), "bodies", "scan "_scan_": the stream went with the body")
        }
        // restored: neither counts
        Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
        Do $$$AssertEquals(..Finding("body-without-header", "BHClnS.Body").deletedElsewhere, "", "restored: no longer deleted")
        Do $$$AssertEquals(..Finding("orphan-body-stream", "^Ens.MessageBodyS").deletedElsewhere, "", "restored: the stream is back")
    }
    Set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM isc_bytehunter_data.Deletion WHERE Scan = ?", other)
    While rs.%Next() {
        Do ##class(isc.bytehunter.data.Deletion).%DeleteId(rs.ID)
    }
    Do ##class(isc.bytehunter.data.OrphanScan).%DeleteId(other)
}

Method FindingIn(scan As %String, kind As %String, target As %String) As %DynamicObject [ Private ]
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(scan, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Return:(finding.kind=kind)&&(finding.target=target) finding
    }
    Quit ""
}

/// The export folder: a full path that can be written to, set from the API
Method TestExportFolder()
{
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).SetExportFolder("relative/exports"), "not a full path")
    Set other = ..Folder("other-exports")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).SetExportFolder(other))
    Set info = ##class(isc.bytehunter.API).ExportInfo()
    Do $$$AssertEquals(info.folder, other)
    Do $$$AssertTrue(info.freeMB > 0, "free space known: "_info.freeMB)
    Do $$$AssertEquals(info.minFreeMB, +##class(isc.bytehunter.Config).Get("CleanupExportMinFreeMB"))
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).SetExportFolder(..Folder("exports")))
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.Config).Set("CleanupExportMinFreeMB", "lots"), "a number")
}

/// Not enough room for the exports: a deletion does not start; a check (no export) does
Method TestNotEnoughRoom()
{
    Set finding = ..Finding("unreferenced-stream", "^BHClnS.DocS")
    Quit:'$isobject(finding)
    Set free = ##class(isc.bytehunter.API).ExportInfo().freeMB
    Do ##class(isc.bytehunter.Config).Set("CleanupExportMinFreeMB", free \ 1 + 1000000)
    Set sc = ##class(isc.bytehunter.API).DeleteOrphans(.id, finding.id, {"confirm": "yes"})
    Do $$$AssertStatusNotOK(sc, "refused")
    Do $$$AssertTrue($system.Status.GetErrorText(sc) [ "Not enough free space", $system.Status.GetErrorText(sc))
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.check, finding.id, {"checkOnly": 1}), "a check needs no room")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.noexport, finding.id, {"checkOnly": 1, "export": 0}))
    Do ##class(isc.bytehunter.Config).Set("CleanupExportMinFreeMB", 1024)
}

/// The daily task deletes exports older than CleanupExportRetentionDays
Method TestExportRetention()
{
    Set finding = ..Finding("unreferenced-stream", "^BHClnS.DocS")
    Quit:'$isobject(finding)
    Set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM isc_bytehunter_data.Deletion WHERE Finding = ? AND CheckOnly = 0 AND Export = 1 AND ExportsRemoved IS NULL", finding.id)
    Do $$$AssertTrue(rs.%Next(), "a deletion with exports (TestDeleteAndRestore)")
    Quit:rs.ID=""
    Set id = rs.ID
    // far enough back that no other deletion on this instance is that old
    &sql(UPDATE isc_bytehunter_data.Deletion SET StartTime = '2000-01-01 00:00:00' WHERE ID = :id)
    Do $$$AssertTrue(##class(isc.bytehunter.orphans.Cleaner).PurgeExports(9000) >= 1)
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.exportsRemovedBy, "task")
    Set key = $order(^isc.bytehunter.Deleted(id, ""), 1, info), file = ""
    For {
        Quit:key=""
        Set:$list(info, 1)="deleted" file = $listget(info, 3)
        Set key = $order(^isc.bytehunter.Deleted(id, key), 1, info)
    }
    Do $$$AssertTrue((file'="")&&'##class(%File).Exists(file), "export file gone: "_file)
}

/// An export written before 0.17.0, staged in ^isc.bytehunter.Export, still restores, and through IRISTEMP
Method TestOldExportRestores()
{
    Set dir = ##class(isc.bytehunter.collect.Namespaces).Resolve(..#NAMESPACE, "BHClnS.Old")
    Set target = $name(@("^|""^^"_dir_"""|BHClnS.Old")@("k"))
    Kill ^isc.bytehunter.Export
    Set ^isc.bytehunter.Export("ref", "k", 1) = $listbuild(target, "", "k")
    Set ^isc.bytehunter.Export("data", "k", 1) = "old", ^isc.bytehunter.Export("data", "k", 1, 1) = "chunk"
    Set file = ..Folder("exports") _ "old-style.gof"
    Do ##class(%File).CreateDirectoryChain(..Folder("exports"))
    Do $$$AssertStatusOK(##class(%Library.Global).Export($namespace, "isc.bytehunter.Export", file, 7, , "-d"), "written the old way")
    Kill ^isc.bytehunter.Export
    Set keys("k") = ""
    Do $$$AssertStatusOK(##class(isc.bytehunter.orphans.Analyzer).RestoreNodes(file, .keys))
    Do $$$AssertEquals($get(@target), "old")
    Do $$$AssertEquals($get(@target@(1)), "chunk")
    Do $$$AssertNotTrue($data(^isc.bytehunter.Export), "not imported into byte-hunter's database")
    Do $$$AssertNotTrue($data(@##class(isc.bytehunter.orphans.Analyzer).Staging(1)), "staging emptied")
}

/// A restore that failed in part puts back the rest when tried again: in a file, what is back already counts
/// as restored when it is the same as in the export
Method TestRestoreNodesAgain()
{
    Set dir = ##class(isc.bytehunter.collect.Namespaces).Resolve(..#NAMESPACE, "BHClnS.Retry")
    Set base = "^|""^^"_dir_"""|BHClnS.Retry"
    Kill @base
    Set @base@("a") = "A", @base@("a", 1) = "a1", @base@("b") = "B", @base@("b", 1, 2) = "b12"
    Set nodes("a", 1) = $listbuild($name(@base@("a")), "", "a"), nodes("b", 1) = $listbuild($name(@base@("b")), "", "b")
    Set file = ..Folder("exports") _ "retry.gof", keys("a") = "", keys("b") = ""
    Do ##class(%File).CreateDirectoryChain(..Folder("exports"))
    Do $$$AssertStatusOK(##class(isc.bytehunter.orphans.Analyzer).ExportNodes(.nodes, file))
    Kill @base
    // b came back with other data: a goes back, b does not
    Set @base@("b") = "other"
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.orphans.Analyzer).RestoreNodes(file, .keys), "b exists again")
    Do $$$AssertEquals($get(@base@("a", 1)), "a1", "a back")
    Do $$$AssertEquals($get(@base@("b")), "other", "b left alone")
    // tried again once b is gone: a is the same as in the export, b goes back
    Kill @base@("b")
    Do $$$AssertStatusOK(##class(isc.bytehunter.orphans.Analyzer).RestoreNodes(file, .keys), "tried again")
    Do $$$AssertEquals($get(@base@("a")) _ $get(@base@("a", 1)) _ $get(@base@("b")) _ $get(@base@("b", 1, 2)), "Aa1Bb12")
    // a that changed since is not the same
    Set @base@("a", 1) = "changed"
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.orphans.Analyzer).RestoreNodes(file, .keys), "a changed")
    Kill @base
    Do ##class(%File).Delete(file)
}

/// The same restore from the API: failed in part, it can be tried again until all is back
Method TestRestoreAgain()
{
    Set finding = ..Finding("unreferenced-stream", "^BHClnS.DocS")
    Quit:'$isobject(finding)
    Set before = ..Checksum("BHClnS.DocS")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding.id, {"confirm": "yes"}))
    Set key = $order(^isc.bytehunter.Deleted(id, ""), 1, info)
    While (key '= "") && ($list(info, 1) '= "deleted") {
        Set key = $order(^isc.bytehunter.Deleted(id, key), 1, info)
    }
    Do $$$AssertTrue(key '= "", "a stream deleted")
    Quit:key=""
    Set ref = $name(^|..#NAMESPACE|BHClnS.DocS(key))
    Set @ref = "in the way"
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).RestoreDeletion(id), "a node in the way")
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertNotEquals(deletion.status, "restored")
    Do $$$AssertTrue(deletion.message [ "failed in part", deletion.message)
    Kill @ref
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id), "tried again")
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "restored")
    Do $$$AssertEquals(..Checksum("BHClnS.DocS"), before, "back as it was")
    Do $$$AssertTrue(deletion.message [ "Restored in full", deletion.message)
}

/// The stream global maps to another database than the scan saw: nothing is deleted there
Method TestMappingChanged()
{
    Set found = ..Finding("unreferenced-stream", "^BHClnS.DocS")
    Quit:'$isobject(found)
    Set finding = ##class(isc.bytehunter.data.OrphanFinding).%OpenId(found.id)
    // as if the scan had seen it in another database (not saved)
    Set finding.Database = "BHELSEWHERE"
    Set ok = ##class(isc.bytehunter.orphans.GlobalStreams).Verify(finding, ..Ids("stream", 1), 0, .context, .reason)
    Do $$$AssertNotTrue(ok, "refused")
    Do $$$AssertTrue(reason [ "now maps them to database "_..#DATADB, reason)
    Do ##class(isc.bytehunter.orphans.GlobalStreams).Finish(finding, .context)
}

/// One process at a time uses the staging global
Method TestStagingLock()
{
    Set analyzer = "isc.bytehunter.orphans.Analyzer"
    Do $$$AssertStatusOK($classmethod(analyzer, "Stage"))
    Do $$$AssertEquals(..OtherCanStage(), 0, "taken: another process cannot have it")
    Do $classmethod(analyzer, "Unstage")
    Do $$$AssertEquals(..OtherCanStage(), 1, "given back")
}

/// Whether another process gets the staging global straight away
Method OtherCanStage() As %String [ Private ]
{
    Kill ^IRIS.Temp.isc.bytehunter.Test
    Job ##class(isc.bytehunter.tests.CleanupStreams).TryStaging()::5
    Quit:'$test "no job"
    For i = 1:1:100 {
        Quit:$data(^IRIS.Temp.isc.bytehunter.Test)
        Hang 0.1
    }
    Set result = $get(^IRIS.Temp.isc.bytehunter.Test, "no answer")
    Kill ^IRIS.Temp.isc.bytehunter.Test
    Quit result
}

ClassMethod TryStaging()
{
    Lock +@##class(isc.bytehunter.orphans.Analyzer).Staging():0
    Set ^IRIS.Temp.isc.bytehunter.Test = $test
    Lock -@##class(isc.bytehunter.orphans.Analyzer).Staging()
}

/// Same compares two subtrees; MergeMissing puts back only what is not there
Method TestSameAndMergeMissing()
{
    Set analyzer = "isc.bytehunter.orphans.Analyzer"
    Kill ^||bh.test
    Set ^||bh.test("x", "k") = 1, ^||bh.test("x", "k", 1) = "one", ^||bh.test("x", "k", 2, "a") = "two"
    Merge ^||bh.test("y", "copy") = ^||bh.test("x", "k")
    Do $$$AssertTrue($classmethod(analyzer, "Same", $name(^||bh.test("x", "k")), $name(^||bh.test("y", "copy"))), "the same")
    Set ^||bh.test("y", "copy", 3) = "extra"
    Do $$$AssertNotTrue($classmethod(analyzer, "Same", $name(^||bh.test("x", "k")), $name(^||bh.test("y", "copy"))), "a node more")
    Kill ^||bh.test("y", "copy", 3)
    Set ^||bh.test("y", "copy", 1) = "uno"
    Do $$$AssertNotTrue($classmethod(analyzer, "Same", $name(^||bh.test("x", "k")), $name(^||bh.test("y", "copy"))), "a value differs")
    // the restore target: one entry changed since, one new, the rest gone
    Kill ^||bh.test("t")
    Set ^||bh.test("t", 1) = "newer", ^||bh.test("t", 9) = "new"
    Do $classmethod(analyzer, "MergeMissing", $name(^||bh.test("x", "k")), $name(^||bh.test("t")))
    Do $$$AssertEquals($get(^||bh.test("t")), 1, "its value back")
    Do $$$AssertEquals($get(^||bh.test("t", 1)), "newer", "changed since: kept")
    Do $$$AssertEquals($get(^||bh.test("t", 9)), "new", "added since: kept")
    Do $$$AssertEquals($get(^||bh.test("t", 2, "a")), "two", "gone: back")
    Kill ^||bh.test
    // files
    Set folder = ..Folder("exports")
    Do ##class(%File).CreateDirectoryChain(folder)
    For name = "one", "two", "three" {
        Set path(name) = folder _ "same-" _ name _ ".bin", file = ##class(%File).%New(path(name))
        Do file.Open("WSN"), file.Write($translate($justify("", 50000), " ", "x") _ $select(name="three": "y", 1: "z")), file.Close()
    }
    Do $$$AssertTrue($classmethod(analyzer, "SameFile", path("one"), path("two")), "same files")
    Do $$$AssertNotTrue($classmethod(analyzer, "SameFile", path("one"), path("three")), "the last byte differs")
    For name = "one", "two", "three" {
        Do ##class(%File).Delete(path(name))
    }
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

/// A folder in the test database's folder
Method Folder(name As %String) As %String [ Private ]
{
    Set dir = ##class(%File).NormalizeDirectory($zconvert(..#DATADB, "L"), $system.Util.ManagerDirectory())
    Quit ##class(%File).NormalizeDirectory(name, dir)
}

ClassMethod UTC(days As %Integer) As %String [ Private ]
{
    Set now = $ztimestamp
    Quit $zdatetime(($piece(now, ",") - days) _ "," _ $piece(now, ",", 2), 3, , 3)
}

Method CreateData() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set sc = $$$OK, nl = $char(13, 10)
    Try {
        $$$ThrowOnError(..Compile("BHClnS.Doc", "Class BHClnS.Doc Extends %Persistent"_nl_"{"_nl_"Property Name As %String;"_nl_"Property Text As %Stream.GlobalCharacter;"_nl_"}"))
        $$$ThrowOnError(..Compile("BHClnS.Body", "Class BHClnS.Body Extends Ens.Request"_nl_"{"_nl_"Property Content As %Stream.GlobalCharacter;"_nl_"}"))
        For i = 1:1:5 {
            Set doc = ##class(BHClnS.Doc).%New()
            Set doc.Name = "doc "_i
            Do doc.Text.Write("text of doc "_i)
            $$$ThrowOnError(doc.%Save())
            Set id = doc.%Id(), ..Ids("doc", i) = id, ..Ids("stream", i) = doc.Text.Id
            Kill doc
            Set ..Ids("data", i) = ^BHClnS.DocD(id)
            Kill:i<=3 ^BHClnS.DocD(id)
        }
        For i = 1, 2 {
            Set lone = ##class(%Stream.GlobalCharacter).%New()
            Do lone.Write("lone "_i)
            $$$ThrowOnError(lone.%Save())
            Set ..Ids("lone", i) = lone.%Id()
        }
        // a body without a header with a stream, then one with an old header: the first is proven old
        For role = "orphan", "referenced" {
            Set body = ##class(BHClnS.Body).%New()
            Do body.Content.Write("content "_role)
            $$$ThrowOnError(body.%Save())
            Set ..Ids("body", role) = body.%Id()
        }
        Set header = ##class(Ens.MessageHeader).%New()
        Set header.MessageBodyClassName = "BHClnS.Body", header.MessageBodyId = ..Ids("body", "referenced"), header.SessionId = 1
        Set header.SourceConfigName = "BHUnit", header.TargetConfigName = "BHUnit", header.TimeCreated = ..UTC(40)
        $$$ThrowOnError(header.%Save())
        // the counters now, recorded as 40 days ago: every stream so far existed then
        For location = "^BHClnS.DocS", "^CacheStream", "^Ens.MessageBodyS" {
            Set ..Ids("counter", location) = $get(@location)
        }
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
        $$$ThrowOnError(##class(%EnsembleMgr).EnableNamespace(..#NAMESPACE, 0))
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
    // enabling interoperability registers the namespace; deleting it does not unregister it
    Kill ^%SYS("Ensemble", "InstalledNamespace", ..#NAMESPACE)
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
