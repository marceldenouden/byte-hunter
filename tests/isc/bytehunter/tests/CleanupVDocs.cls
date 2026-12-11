/// Deleting HL7 messages (Byte Killer step 5a), on an interop namespace whose messages are known. Ages come from
/// an old header: a message below the highest body ID of a header from 40 days ago is old.
/// <ul>
/// <li>R1 has a header; O1 is a clone of R1 without one: they share their segments. Deleting O1 must leave R1
/// whole, and the restore must make O1 a user of those segments again.</li>
/// <li>O2: a message of its own, no header: its segments go with it.</li>
/// <li>A batch (file, batch, two messages), no headers: deleting its top deletes the rest with it.</li>
/// <li>X: no header, but Y, a copy of it (OriginalDocId = X), has one: deleting X would delete Y, so X stays.</li>
/// <li>R2 has a header, saved last: the age proof for the others.</li>
/// </ul>
Class isc.bytehunter.tests.CleanupVDocs Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHCLNV";

Parameter DATADB = "BHCLNVDATA";

Property ScanId As %String;

/// IDs by role
Property Ids As %String [ MultiDimensional ];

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
        $$$ThrowOnError(##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "analyzers": ["interop"], "wait": 1}))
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
    For name = "CleanupEnabled", "CleanupExportFolder" {
        If ..Saved(name, "set") {
            Set ^isc.bytehunter.Config(name) = ..Saved(name)
        } Else {
            Kill ^isc.bytehunter.Config(name)
        }
    }
    Quit ..DropNamespace()
}

/// Delete the orphaned messages with their segments and batch, keep X; then put everything back
Method TestDeleteAndRestore()
{
    Set finding = ..Finding("body-without-header", "EnsLib.HL7.Message")
    Do $$$AssertTrue($isobject(finding), "finding for EnsLib.HL7.Message")
    Quit:'$isobject(finding)
    Do $$$AssertTrue(finding.deletable, "deletable: "_finding.notDeletable)
    // O1, O2, X and the 4 documents of the batch
    Do $$$AssertEquals(finding.orphans, 7)
    For role = "R1", "O1", "O2", "X", "R2" {
        Set before(role) = ..Text(..Ids(role))
    }
    Set ptr = 0, list = ..Ids("batch")
    While $listnext(list, ptr, doc) {
        Set before("batch", doc) = ..Text(doc)
    }
    Set segmentsO2 = ..Segments(..Ids("O2"))

    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding.id, {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertEquals(deletion.deleted, 6, "O1, O2 and the batch")
    Do $$$AssertEquals(deletion.skipped, 1, "X")
    Do $$$AssertTrue($listget(^isc.bytehunter.Deleted(id, ..Ids("X")), 3) [ "would also delete document "_..Ids("Y"), "X kept: "_$listget(^isc.bytehunter.Deleted(id, ..Ids("X")), 3))
    For role = "O1", "O2" {
        Do $$$AssertNotTrue(..Exists(..Ids(role)), role_" deleted")
    }
    Set ptr = 0, list = ..Ids("batch"), with = 0
    While $listnext(list, ptr, doc) {
        Do $$$AssertNotTrue(..Exists(doc), "batch document "_doc_" deleted")
        Set:$listget(^isc.bytehunter.Deleted(id, doc), 4)'="" with = with + 1
    }
    Do $$$AssertTrue(with >= 1, "documents of the batch recorded as deleted with another: "_with)
    // R1 keeps the segments it shared with O1; the segments only O2 used are gone
    Do $$$AssertEquals(..Text(..Ids("R1")), before("R1"), "R1 whole")
    Set ptr = 0, gone = 0
    While $listnext(segmentsO2, ptr, segment) {
        Set:'$data(@..SegmentRef(segment)) gone = gone + 1
    }
    Do $$$AssertEquals(gone, $listlength(segmentsO2), "the segments of O2 deleted with it")
    Do $$$AssertTrue(..Exists(..Ids("X")) && ..Exists(..Ids("Y")), "X and Y still there")

    // and back
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).status, "restored")
    For role = "R1", "O1", "O2", "X", "R2" {
        Do $$$AssertEquals(..Text(..Ids(role)), before(role), role_" as it was")
    }
    Set ptr = 0, list = ..Ids("batch")
    While $listnext(list, ptr, doc) {
        Do $$$AssertEquals(..Text(doc), before("batch", doc), "batch document "_doc_" as it was")
    }
    // O1 uses the shared segments again, next to R1
    Set ptr = 0, segments = ..Segments(..Ids("O1")), users = 0
    While $listnext(segments, ptr, segment) {
        Set:$data(@..SegmentRef(segment)@(0, ..Ids("O1")))&&$data(@..SegmentRef(segment)@(0, ..Ids("R1"))) users = users + 1
    }
    Do $$$AssertEquals(users, $listlength(segments), "every shared segment has O1 and R1 as users")
    Do $$$AssertEquals(..Rows("SELECT COUNT(*) FROM EnsLib_HL7.Message WHERE ParentId IS NOT NULL"), ..Ids("children"), "the batch children found through SQL")
}

Method Finding(kind As %String, target As %String) As %DynamicObject [ Private ]
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Return:(finding.kind=kind)&&(finding.target=target) finding
    }
    Quit ""
}

/// The message as ER7, "" when it does not exist
Method Text(id As %String) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set message = ##class(EnsLib.HL7.Message).%OpenId(id)
    Quit:'$isobject(message) ""
    Quit message.OutputToString()
}

Method Exists(id As %String) As %Boolean [ Private ]
{
    Quit $data(^|..#NAMESPACE|EnsLib.H.MessageD(id))>0
}

/// The segment IDs of a message
Method Segments(id As %String) As %List [ Private ]
{
    Set list = ""
    For i = 1:1:+$get(^|..#NAMESPACE|EnsLib.H.MessageD(id, "segs")) {
        Set list = list _ $listbuild(^|..#NAMESPACE|EnsLib.H.MessageD(id, "segs", i))
    }
    Quit list
}

Method SegmentRef(segment As %String) As %String [ Private ]
{
    Set base = "^|""" _ ..#NAMESPACE _ """|EnsHL7.Segment"
    Quit:segment["," $name(@base@($piece(segment, ","), $piece(segment, ",", 2)))
    Quit $name(@base@(segment))
}

Method Rows(sql As %String) As %Integer [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set rs = ##class(%SQL.Statement).%ExecDirect(, sql)
    Quit:rs.%SQLCODE<0 "SQLCODE "_rs.%SQLCODE
    Do rs.%Next()
    Quit rs.%GetData(1)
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
    Set sc = $$$OK, old = ..UTC(40), cr = $char(13)
    Try {
        Set r1 = ..Message("R1")
        Do ..Header(r1.%Id(), old)
        Set o1 = r1.%ConstructClone(1)
        $$$ThrowOnError(o1.%Save())
        Set ..Ids("O1") = o1.%Id()
        Kill r1, o1
        Set o2 = ..Message("O2")
        Kill o2
        // a batch: file > batch > two messages
        Set text = "FHS|^~\&|A|B"_cr_"BHS|^~\&|A|B"_cr_"MSH|^~\&|A|B|C|D|20260101||ADT^A01|1|P|2.5"_cr_"PID|1||123"_cr
            _ "MSH|^~\&|A|B|C|D|20260101||ADT^A01|2|P|2.5"_cr_"PID|1||456"_cr_"BTS|2"_cr_"FTS|1"_cr
        Set batch = ##class(EnsLib.HL7.Message).ImportFromString(text, .sc)
        $$$ThrowOnError(sc)
        $$$ThrowOnError(batch.%Save())
        Kill batch
        Set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID, ParentId FROM EnsLib_HL7.Message WHERE ID > ? ORDER BY ID", ..Ids("O2"))
        Set (list, children) = ""
        While rs.%Next() {
            Set list = list _ $listbuild(rs.ID), children = children + (rs.ParentId '= "")
        }
        Set ..Ids("batch") = list, ..Ids("children") = children
        // X, and Y copied from it, with a header
        Set x = ..Message("X")
        Set y = x.%ConstructClone(1)
        Set y.OriginalDocId = x.%Id()
        $$$ThrowOnError(y.%Save())
        Set ..Ids("Y") = y.%Id()
        Do ..Header(y.%Id(), old)
        Kill x, y
        Set r2 = ..Message("R2")
        Do ..Header(r2.%Id(), old)
        Kill r2
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

/// Save a message, its ID in Ids(role)
Method Message(role As %String) As %RegisteredObject [ Private ]
{
    Set cr = $char(13)
    Set message = ##class(EnsLib.HL7.Message).ImportFromString("MSH|^~\&|A|B|C|D|20260101||ADT^A01|"_role_"|P|2.5"_cr_"PID|1||"_role_cr_"PV1|1|I"_cr, .sc)
    $$$ThrowOnError(sc)
    $$$ThrowOnError(message.%Save())
    Set ..Ids(role) = message.%Id()
    Quit message
}

/// Save a header for a message, created at <var>time</var> (UTC), in session 1
Method Header(bodyId As %String, time As %String) [ Private ]
{
    Set header = ##class(Ens.MessageHeader).%New()
    Set header.MessageBodyClassName = "EnsLib.HL7.Message", header.MessageBodyId = bodyId, header.SessionId = 1
    Set header.SourceConfigName = "BHUnit", header.TargetConfigName = "BHUnit", header.TimeCreated = time
    $$$ThrowOnError(header.%Save())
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
