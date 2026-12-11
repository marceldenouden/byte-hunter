/// Deleting interoperability orphans (Byte Killer step 2), on an interop namespace whose orphans are known.
/// Ages come from old headers: a body below the highest body ID of a header from 40 days ago is old.
/// <ul>
/// <li>BHClnI.Body 1-3: bodies without a header, each with a stream, a serial object with a stream and a list
/// of two streams. A test adds a header for body 3 after the scan: it must stay. Body 4 has an old header.</li>
/// <li>BHClnI.Keep: ENSPURGE = 0, never deleted. EnsLib.HL7.Message: deletable since step 5a.</li>
/// <li>Ens.StreamContainer: one without a header holds a file stream: it goes with a copy of the file.</li>
/// <li>A header whose body does not exist, and a business process whose session has no headers.</li>
/// </ul>
Class isc.bytehunter.tests.CleanupInterop Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHCLNI";

Parameter DATADB = "BHCLNIDATA";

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

Method TestBeforeDeleting()
{
    Set finding = ..Finding("body-without-header", "BHClnI.Body")
    Do $$$AssertTrue($isobject(finding), "finding for BHClnI.Body")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 3)
    Do $$$AssertTrue(finding.deletable, "deletable: "_finding.notDeletable)
    For kind = "header-without-body", "process-without-session" {
        Set target = $select(kind="header-without-body": "Ens.MessageHeader", 1: "Ens.BusinessProcess")
        Set finding = ..Finding(kind, target)
        Do $$$AssertTrue($isobject(finding)&&finding.deletable, kind_" deletable")
    }
}

/// Classes with ENSPURGE = 0 are kept, as the purge keeps them; HL7 messages can go since step 5a (see CleanupVDocs)
Method TestRefused()
{
    Set finding = ..Finding("body-without-header", "EnsLib.HL7.Message")
    Do $$$AssertTrue($isobject(finding), "finding for EnsLib.HL7.Message")
    Quit:'$isobject(finding)
    Do $$$AssertTrue(finding.deletable, "HL7 deletable: "_finding.notDeletable)
    Set finding = ..Finding("body-without-header", "BHClnI.Keep")
    Do $$$AssertTrue($isobject(finding)&&'finding.deletable, "BHClnI.Keep not deletable")
    Do $$$AssertTrue($isobject(finding)&&(finding.notDeletable [ "ENSPURGE"), $select($isobject(finding): finding.notDeletable, 1: ""))
}

/// A body holding a file stream goes with a copy of the file in its export, and the restore puts the file back
Method TestFileStreamBody()
{
    Set finding = ..Finding("body-without-header", "Ens.StreamContainer")
    Do $$$AssertTrue($isobject(finding), "finding for Ens.StreamContainer")
    Quit:'$isobject(finding)
    Do $$$AssertTrue(finding.deletable, "deletable: "_finding.notDeletable)
    Set path = ..Ids("file"), content = ..Content(path)
    Do $$$AssertTrue(##class(%File).Exists(path), "the container's file "_path)
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding.id, {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertEquals(deletion.deleted, 1)
    Do $$$AssertNotTrue(..Exists("Ens.StreamContainer", ..Ids("container")), "container deleted")
    Do $$$AssertNotTrue(##class(%File).Exists(path), "its file deleted with it")
    // the export: a folder with the nodes and a copy of the file
    Set export = $listget(^isc.bytehunter.Deleted(id, ..Ids("container")), 3)
    Do $$$AssertTrue(##class(%File).Exists(##class(%File).NormalizeFilename("nodes.gof", export)), "nodes.gof in "_export)
    Set nodes = ##class(%File).GetFileSize(##class(%File).NormalizeFilename("nodes.gof", export))
    Do $$$AssertEquals(deletion.exportBytes, nodes + $length(content), "the export size: nodes.gof and the copy of the file")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
    Do $$$AssertTrue(..Exists("Ens.StreamContainer", ..Ids("container")), "container back")
    Do $$$AssertEquals(..Content(path), content, "its file back as it was")
}

ClassMethod Content(path As %String) As %String [ Private ]
{
    Set file = ##class(%Stream.FileBinary).%New()
    Do file.LinkToFile(path)
    Quit file.Read(1000000)
}

/// Delete the bodies with their streams, in one export; a body a header points to since the scan stays.
/// Then put them back from the export.
Method TestDeleteAndRestoreBodies()
{
    Set finding = ..Finding("body-without-header", "BHClnI.Body")
    Quit:'$isobject(finding)
    // a header for body 3 since the scan
    Do ..Header("BHClnI.Body", ..Ids("body", 3), ..UTC(1))
    Set before = ..Checksum("Ens.MessageBodyD,Ens.MessageBodyS")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding.id, {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertEquals(deletion.deleted, 2)
    Do $$$AssertEquals(deletion.skipped, 1)
    Do $$$AssertTrue($listget(^isc.bytehunter.Deleted(id, ..Ids("body", 3)), 3) [ "points to it", "body 3 kept: header")
    For i = 1, 2 {
        Do $$$AssertNotTrue($data(^|..#NAMESPACE|Ens.MessageBodyD(..Ids("body", i))), "body "_i_" deleted")
        Set streams = ..Ids("streams", i), ptr = 0, left = 0
        While $listnext(streams, ptr, stream) {
            Set:$data(^|..#NAMESPACE|Ens.MessageBodyS(stream)) left = left + 1
        }
        Do $$$AssertEquals(left, 0, "the 4 streams of body "_i_" deleted with it")
    }
    Do $$$AssertTrue($data(^|..#NAMESPACE|Ens.MessageBodyD(..Ids("body", 3))), "body 3 still there")
    Do $$$AssertTrue($data(^|..#NAMESPACE|Ens.MessageBodyD(..Ids("body", 4))), "body 4, with a header, still there")
    // one export file for both
    Set key = "", files = ""
    For {
        Set key = $order(^isc.bytehunter.Deleted(id, key), 1, info)
        Quit:key=""
        Set:$list(info, 1)="deleted" files($listget(info, 3)) = ""
    }
    Set file = $order(files(""))
    Do $$$AssertTrue((file'="")&&($order(files(file))="")&&##class(%File).DirectoryExists(file), "one export folder: "_file)
    // and back, with their indexes
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
    Do $$$AssertEquals(..Checksum("Ens.MessageBodyD,Ens.MessageBodyS"), before, "bodies and streams as they were")
    Do $$$AssertEquals(..Rows("SELECT COUNT(*) FROM BHClnI.Body WHERE Name IN ('body 1', 'body 2')"), 2, "found through the Name index")
    Do $$$AssertEquals(..Rows("SELECT COUNT(*) FROM BHClnI.Body"), 4, "and in the extent")
    // marked restored: the finding can be checked again
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).status, "restored")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.check, finding.id, {"checkOnly": 1}), "check after the restore")
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(check).deleted, 2, "both restored bodies would go again")
}

/// A header without a body and a business process without headers, deleted and put back
Method TestHeaderAndProcess()
{
    For kind = "header-without-body", "process-without-session" {
        Set class = $select(kind="header-without-body": "Ens.MessageHeader", 1: "Ens.BusinessProcess")
        Set finding = ..Finding(kind, class), object = ..Ids($piece(kind, "-"))
        Continue:'$isobject(finding)
        Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding.id, {"confirm": "yes"}))
        Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
        Do $$$AssertEquals(deletion.status, "completed", kind_": "_deletion.message)
        Do $$$AssertEquals(deletion.deleted, 1, kind)
        Do $$$AssertNotTrue(..Exists(class, object), class_" "_object_" deleted")
        Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
        Do $$$AssertTrue(..Exists(class, object), class_" "_object_" back")
    }
    Do $$$AssertEquals(..Rows("SELECT COUNT(*) FROM Ens.MessageHeader WHERE MessageBodyId = '999999'"), 1, "the header found through its index again")
}

Method Finding(kind As %String, target As %String) As %DynamicObject [ Private ]
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Return:(finding.kind=kind)&&(finding.target=target) finding
    }
    Quit ""
}

Method Exists(class As %String, id As %String) As %Boolean [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Quit $classmethod(class, "%ExistsId", id)
}

/// The single value a query returns in the test namespace
Method Rows(sql As %String) As %Integer [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set rs = ##class(%SQL.Statement).%ExecDirect(, sql)
    Quit:rs.%SQLCODE<0 "SQLCODE "_rs.%SQLCODE
    Do rs.%Next()
    Quit rs.%GetData(1)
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
    Set sc = $$$OK, nl = $char(13, 10), old = ..UTC(40)
    Try {
        $$$ThrowOnError(..Compile("BHClnI.Part", "Class BHClnI.Part Extends %SerialObject"_nl_"{"_nl_"Property Label As %String;"_nl_"Property Note As %Stream.GlobalCharacter;"_nl_"}"))
        Set text = "Class BHClnI.Body Extends Ens.Request"_nl_"{"_nl_"Property Name As %String;"_nl
            _ "Property Text As %Stream.GlobalCharacter;"_nl_"Property Part As BHClnI.Part;"_nl_"Property Items As list Of %Stream.GlobalCharacter;"_nl
            _ "Index NameIdx On Name;"_nl_"}"
        $$$ThrowOnError(..Compile("BHClnI.Body", text))
        $$$ThrowOnError(..Compile("BHClnI.Keep", "Class BHClnI.Keep Extends Ens.Request"_nl_"{"_nl_"Parameter ENSPURGE = 0;"_nl_"Property Name As %String;"_nl_"}"))
        For i = 1:1:4 {
            Set body = ##class(BHClnI.Body).%New()
            Set body.Name = "body "_i
            Do body.Text.Write("text of body "_i)
            Set body.Part.Label = "part "_i
            Do body.Part.Note.Write("note of body "_i)
            For j = 1, 2 {
                Set item = ##class(%Stream.GlobalCharacter).%New()
                Do item.Write("item "_j_" of body "_i)
                Do body.Items.Insert(item)
            }
            $$$ThrowOnError(body.%Save())
            Set id = body.%Id(), ..Ids("body", i) = id
            Kill body
            Set body = ##class(BHClnI.Body).%OpenId(id)
            Set streams = $listbuild(body.Text.Id, body.Part.Note.Id, body.Items.GetAt(1).Id, body.Items.GetAt(2).Id)
            Set ..Ids("streams", i) = streams
            Kill body
            If i = 3 {
                Set keep = ##class(BHClnI.Keep).%New()
                Set keep.Name = "kept"
                $$$ThrowOnError(keep.%Save())
            }
        }
        Do ..Header("BHClnI.Body", ..Ids("body", 4), old)

        // a stream container with a file stream, and one with a header
        Set file = ##class(%Stream.FileCharacter).%New()
        Do file.Write("a file")
        $$$ThrowOnError(file.%Save())
        Set container = ##class(Ens.StreamContainer).%New(file)
        $$$ThrowOnError(container.%Save())
        Set ..Ids("container") = container.%Id(), ..Ids("file") = file.Filename
        Set other = ##class(Ens.StreamContainer).%New(##class(%Stream.GlobalCharacter).%New())
        $$$ThrowOnError(other.%Save())
        Do ..Header("Ens.StreamContainer", other.%Id(), old)

        // an HL7 message without a header, and one with
        Set cr = $char(13)
        For role = "orphan", "referenced" {
            Set message = ##class(EnsLib.HL7.Message).ImportFromString("MSH|^~\&|A|B|C|D|20260101||ADT^A01|9|P|2.5"_cr_"PID|1||789"_cr, .sc)
            $$$ThrowOnError(sc)
            $$$ThrowOnError(message.%Save())
            Do:role="referenced" ..Header("EnsLib.HL7.Message", message.%Id(), old)
            Kill message
        }

        Set ..Ids("header") = ..Header("BHClnI.Body", 999999, old)
        Set rs = ##class(%SQL.Statement).%ExecDirect(, "INSERT INTO Ens.BusinessProcess (%SessionId, %TimeCreated) VALUES (77, ?)", old)
        $$$ThrowOnError($select(rs.%SQLCODE<0: $$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message), 1: $$$OK))
        Set ..Ids("process") = rs.%ROWID
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

/// Save a header for a body, created at <var>time</var> (UTC), in session 1. Returns its ID.
Method Header(class As %String, bodyId As %String, time As %String) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set header = ##class(Ens.MessageHeader).%New()
    Set header.MessageBodyClassName = class
    Set header.MessageBodyId = bodyId
    Set header.SessionId = 1
    Set header.SourceConfigName = "BHUnit", header.TargetConfigName = "BHUnit"
    Set header.TimeCreated = time
    $$$ThrowOnError(header.%Save())
    Quit header.%Id()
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
