/// Deleting stream files nothing refers to (Byte Killer step 4), on an interop namespace whose files are known.
/// Files are made old with touch (Unix): 40 days ago, the minimum age 31 days.
/// <ul>
/// <li>BHClnF.Doc 1-4, each with a file in a LOCATION folder. The data of 1, 2 and 3 is killed: their files are
/// orphans. After the scan file 2 grows (in use) and document 3 comes back: both must stay.</li>
/// <li>BHClnF.Doc 5: its file is deleted, the reference stays: a missing file, nothing to delete.</li>
/// <li>BHClnF.Body: a message body without a header, with a file: an orphan-body-file, never deleted on its own.</li>
/// </ul>
Class isc.bytehunter.tests.CleanupFiles Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHCLNF";

Parameter DATADB = "BHCLNFDATA";

Property ScanId As %String;

/// File names by role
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
        $$$ThrowOnError(##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "analyzers": ["interop", "file-streams"], "wait": 1}))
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
    Set finding = ..Finding("unreferenced-file", ..Folder("located"))
    Do $$$AssertTrue($isobject(finding), "finding for the LOCATION folder")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 3)
    Do $$$AssertTrue(finding.deletable, "deletable: "_finding.notDeletable)
}

/// Files of orphaned bodies and missing files are not deleted
Method TestRefused()
{
    Set found = 0
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Continue:(finding.kind'="orphan-body-file")&&(finding.kind'="missing-file")
        Set found = found + 1
        Do $$$AssertNotTrue(finding.deletable, finding.kind_" not deletable")
        Do $$$AssertTrue(finding.notDeletable [ $select(finding.kind="missing-file": "Nothing to delete", 1: "belong to message bodies"), finding.notDeletable)
    }
    Do $$$AssertEquals(found, 2, "an orphan-body-file and a missing-file finding")
}

/// File 1 goes, as a copy in the export; file 2 grew and document 3 came back, so those stay. Then put back.
Method TestDeleteAndRestore()
{
    Set finding = ..Finding("unreferenced-file", ..Folder("located"))
    Quit:'$isobject(finding)
    Set folder = ..Folder("located")
    // since the scan: file 2 grows, document 3 comes back
    Set file = ##class(%Stream.FileBinary).%New()
    Do file.LinkToFile(folder_..Ids("file", 2))
    Do file.MoveToEnd(), file.Write(" and more")
    Do file.%Save()
    Kill file
    Set ^|..#NAMESPACE|BHClnF.DocD(..Ids("doc", 3)) = ..Ids("data", 3)
    Set content = ..Content(folder_..Ids("file", 1))
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding.id, {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertEquals(deletion.deleted, 1)
    Do $$$AssertEquals(deletion.skipped, 2)
    Do $$$AssertTrue($listget(^isc.bytehunter.Deleted(id, ..Ids("file", 2)), 3) [ "size changed", "file 2 kept: it grew")
    Do $$$AssertTrue($listget(^isc.bytehunter.Deleted(id, ..Ids("file", 3)), 3) [ "refers to it", "file 3 kept: document 3 is back")
    Do $$$AssertNotTrue(##class(%File).Exists(folder_..Ids("file", 1)), "file 1 deleted")
    For i = 2, 3, 4 {
        Do $$$AssertTrue(##class(%File).Exists(folder_..Ids("file", i)), "file "_i_" still there")
    }
    // the copy in the export folder
    Set export = $listget(^isc.bytehunter.Deleted(id, ..Ids("file", 1)), 3)
    Do $$$AssertTrue(##class(%File).DirectoryExists(export), "export folder "_export)
    Do $$$AssertEquals(..Content(##class(%File).NormalizeFilename(..Ids("file", 1), export)), content, "copied")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
    Do $$$AssertEquals(..Content(folder_..Ids("file", 1)), content, "back as it was")
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).status, "restored")
}

Method Finding(kind As %String, target As %String) As %DynamicObject [ Private ]
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Return:(finding.kind=kind)&&(##class(%File).NormalizeDirectory(finding.target)=target) finding
    }
    Quit ""
}

ClassMethod Content(path As %String) As %String [ Private ]
{
    Set file = ##class(%Stream.FileBinary).%New()
    Do file.LinkToFile(path)
    Quit file.Read(1000000)
}

/// A folder in the test database's folder, with a trailing separator
Method Folder(name As %String) As %String [ Private ]
{
    Set dir = ##class(%File).NormalizeDirectory($zconvert(..#DATADB, "L"), $system.Util.ManagerDirectory())
    Quit ##class(%File).NormalizeDirectory(name, dir)
}

/// Last changed 40 days ago
ClassMethod MakeOld(path As %String) [ Private ]
{
    Set rc = $zf(-100, "", "touch", "-d", "40 days ago", path)
    $$$ThrowOnError($select(rc=0: $$$OK, 1: $$$ERROR($$$GeneralError, "touch failed for "_path)))
}

ClassMethod UTC(days As %Integer) As %String [ Private ]
{
    Set now = $ztimestamp
    Quit $zdatetime(($piece(now, ",") - days) _ "," _ $piece(now, ",", 2), 3, , 3)
}

Method CreateData() As %Status [ Private ]
{
    Set located = ..Folder("located")
    Do ##class(%File).CreateDirectoryChain(located)
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set sc = $$$OK, nl = $char(13, 10)
    Try {
        Set text = "Class BHClnF.Doc Extends %Persistent"_nl_"{"_nl_"Property Loc As %Stream.FileBinary(LOCATION = """_located_""");"_nl_"}"
        $$$ThrowOnError(..Compile("BHClnF.Doc", text))
        $$$ThrowOnError(..Compile("BHClnF.Body", "Class BHClnF.Body Extends Ens.Request"_nl_"{"_nl_"Property File As %Stream.FileCharacter;"_nl_"}"))
        For i = 1:1:5 {
            Set doc = ##class(BHClnF.Doc).%New()
            Do doc.Loc.Write("file of doc "_i)
            $$$ThrowOnError(doc.%Save())
            Set id = doc.%Id(), path = doc.Loc.Filename
            Set ..Ids("doc", i) = id, ..Ids("file", i) = $piece(path, "/", $length(path, "/"))
            Kill doc
            Do ..MakeOld(path)
            Set ..Ids("data", i) = ^BHClnF.DocD(id)
            Kill:i<=3 ^BHClnF.DocD(id)
            Do:i=5 ##class(%File).Delete(path)
        }
        // a body without a header with a file, then one with an old header: the first is proven old
        For role = "orphan", "referenced" {
            Set body = ##class(BHClnF.Body).%New()
            Do body.File.Write("content "_role)
            $$$ThrowOnError(body.%Save())
            Set ..Ids("body", role) = body.%Id()
            Do ..MakeOld(body.File.Filename)
        }
        Set header = ##class(Ens.MessageHeader).%New()
        Set header.MessageBodyClassName = "BHClnF.Body", header.MessageBodyId = ..Ids("body", "referenced"), header.SessionId = 1
        Set header.SourceConfigName = "BHUnit", header.TargetConfigName = "BHUnit", header.TimeCreated = ..UTC(40)
        $$$ThrowOnError(header.%Save())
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
