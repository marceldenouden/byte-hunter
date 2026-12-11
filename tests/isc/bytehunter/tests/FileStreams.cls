/// The file-streams analyzer, on an interop namespace with stream files whose fate is known. Files are made
/// old with touch (Unix): "old" is 40 days ago, the minimum age 31 days.
/// <ul>
/// <li>BHFil.Doc 1: a file stream in the default folder, one in a LOCATION folder and an old
/// %Library.FileCharacterStream, all referenced and old.</li>
/// <li>BHFil.Doc 2: the same, then its data node killed: its 3 files are orphans, and so is a file stream saved
/// on its own. BHFil.Doc 4 later: too young to tell.</li>
/// <li>BHFil.Doc 3: its file is deleted, the reference stays: a missing file.</li>
/// <li>BHFil.Body (an Ens.Request with a file stream): one with a header, one without. The file of the orphan
/// body is held only by it. A file stream that is a message body is referenced.</li>
/// </ul>
Class isc.bytehunter.tests.FileStreams Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHFILE";

Parameter DATADB = "BHFILEDATA";

Property ScanId As %String;

/// File names by role
Property Ids As %String [ MultiDimensional ];

Property Before As %String;

Method OnBeforeAllTests() As %Status
{
    Set sc = $$$OK
    Try {
        $$$ThrowOnError(..CreateNamespace())
        $$$ThrowOnError(..CreateData())
        Set db = ..#DATADB, time = $zdatetime($horolog - 40, 3), location = "^Ens.MessageBodyD", value = ..Ids("counter")
        &sql(INSERT INTO isc_bytehunter_data.CounterHistory (Database, Location, Kind, ReadAt, Value) VALUES (:db, :location, 'id', :time, :value))
        $$$ThrowOnError($select(SQLCODE=0: $$$OK, 1: $$$ERROR($$$SQLError, SQLCODE, $get(%msg))))
        Set ..Before = ..Checksum()
        Set sc = ##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "analyzers": ["interop", "file-streams"], "wait": 1})
        Set ..ScanId = id
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

Method OnAfterAllTests() As %Status
{
    Do:..ScanId'="" ##class(isc.bytehunter.data.OrphanScan).%DeleteId(..ScanId)
    Set db = ..#DATADB
    &sql(DELETE FROM isc_bytehunter_data.CounterHistory WHERE Database = :db)
    Quit ..DropNamespace()
}

Method TestScanCompleted()
{
    Set scan = ##class(isc.bytehunter.API).GetOrphanScan(..ScanId)
    Do $$$AssertEquals(scan.status, "completed", "scan completed: "_scan.message)
    Do $$$AssertEquals(scan.message, "", "every folder judged")
}

/// The database's stream folder: the files of Doc 2 (default folder and old class) and a standalone file
Method TestDefaultFolder()
{
    Set finding = ..Finding("unreferenced-file", ..Folder("stream"))
    Do $$$AssertTrue($isobject(finding), "finding for the stream folder")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.confidence, "medium")
    Do $$$AssertEquals(finding.database, ..#DATADB)
    Do $$$AssertEquals(finding.orphans, 3)
    Do $$$AssertEquals(finding.unproven, 1, "Doc 4's file is too young")
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Sorted(..Ids("orphan", "default")_","_..Ids("orphan", "old")_","_..Ids("orphan", "lone")))
    Set bytes = 0
    For role = "default", "old", "lone" {
        Set bytes = bytes + ##class(%File).GetFileSize(..Folder("stream")_..Ids("orphan", role))
    }
    Do $$$AssertEquals(finding.bytes, bytes, "the files' size")
}

/// The LOCATION folder of one class: high confidence
Method TestLocationFolder()
{
    Set finding = ..Finding("unreferenced-file", ..Folder("located"))
    Do $$$AssertTrue($isobject(finding), "finding for the LOCATION folder")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.confidence, "high")
    Do $$$AssertEquals(finding.orphans, 1)
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Ids("orphan", "located"))
    Do $$$AssertTrue(finding.notes [ "BHFil.Doc", finding.notes)
}

/// The file only the orphan body refers to; the body with a header keeps its file referenced
Method TestOrphanBodyFile()
{
    Set finding = ..Finding("orphan-body-file", ..Folder("stream"))
    Do $$$AssertTrue($isobject(finding), "finding for the file of the orphan body")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 1)
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Ids("orphan", "body"))
    Do $$$AssertTrue(finding.notes [ "BHFil.Body (1)", finding.notes)
}

/// Doc 3 refers to a file that is gone
Method TestMissingFile()
{
    Set finding = ..Finding("missing-file", "BHFil.Doc")
    Do $$$AssertTrue($isobject(finding), "finding for the missing file")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 1)
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Folder("stream")_..Ids("missing"))
}

/// Referenced files are never candidates, old as they are
Method TestReferenced()
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Continue:finding.analyzer'="file-streams"
        Set keys = "," _ ..Join(##class(isc.bytehunter.API).GetCandidates(finding.id, 0)) _ ","
        Set role = ""
        For {
            Set role = $order(..Ids("referenced", role), 1, name)
            Quit:role=""
            Do $$$AssertNotTrue(keys [ (","_name_","), role_" ("_name_") is referenced")
        }
    }
}

Method TestReadOnly()
{
    Do $$$AssertEquals(..Checksum(), ..Before, "the files and globals are unchanged")
}

Method Finding(kind As %String, target As %String) As %DynamicObject [ Private ]
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Return:(finding.kind=kind)&&(finding.target=target) finding
    }
    Quit ""
}

Method Join(array As %DynamicArray) As %String [ Private ]
{
    Set text = "", iter = array.%GetIterator()
    While iter.%GetNext(, .value) {
        Set text = text _ $select(text="": "", 1: ",") _ value
    }
    Quit text
}

/// Comma separated names in $order order
ClassMethod Sorted(names As %String) As %String [ Private ]
{
    For i = 1:1:$length(names, ",") {
        Set sorted($piece(names, ",", i)) = ""
    }
    Set (name, list) = ""
    For {
        Set name = $order(sorted(name))
        Quit:name=""
        Set list = list _ $select(list="": "", 1: ",") _ name
    }
    Quit list
}

/// A folder in the test database's folder, with a trailing separator
Method Folder(name As %String) As %String [ Private ]
{
    Set dir = ##class(%File).NormalizeDirectory($zconvert(..#DATADB, "L"), $system.Util.ManagerDirectory())
    Quit ##class(%File).NormalizeDirectory(name, dir)
}

/// Names, sizes and times of the files, and the data globals
Method Checksum() As %String [ Private ]
{
    Set crc = 0
    For folder = ..Folder("stream"), ..Folder("located") {
        Set rs = ##class(%ResultSet).%New("%File:FileSet")
        Do rs.Execute(folder, "*", , 0)
        While rs.Next() {
            Set crc = $zcrc(crc _ rs.Get("Name") _ rs.Get("Size") _ rs.Get("DateModified"), 7)
        }
    }
    For global = "BHFil.DocD", "Ens.MessageBodyD", "Ens.MessageHeaderD" {
        Set ref = "^|""" _ ..#NAMESPACE _ """|" _ global
        For {
            Set ref = $query(@ref)
            Quit:ref=""
            Set crc = $zcrc(crc _ ref _ $get(@ref), 7)
        }
    }
    Quit crc
}

/// Last changed 40 days ago
ClassMethod MakeOld(path As %String) [ Private ]
{
    Set rc = $zf(-100, "", "touch", "-d", "40 days ago", path)
    $$$ThrowOnError($select(rc=0: $$$OK, 1: $$$ERROR($$$GeneralError, "touch failed for "_path)))
}

/// File name of a stream's file
ClassMethod Name(stream As %Stream.Object) As %String [ Private ]
{
    Set path = stream.Filename
    Quit $piece(path, "/", $length(path, "/"))
}

/// A document with a stream of each kind, saved; its file names in names(kind), its files made old
Method NewDoc(text As %String, Output names) As %Persistent [ Private ]
{
    Set doc = $classmethod("BHFil.Doc", "%New")
    Do doc.Def.Write(text_" default")
    Do doc.Loc.Write(text_" located")
    Do doc.Old.Write(text_" old")
    $$$ThrowOnError(doc.%Save())
    Set names("default") = ..Name(doc.Def), names("located") = ..Name(doc.Loc), names("old") = ..Name(doc.Old)
    For stream = doc.Def, doc.Loc, doc.Old {
        Do ..MakeOld(stream.Filename)
    }
    Quit doc
}

Method CreateData() As %Status [ Private ]
{
    Set located = ..Folder("located")
    Do ##class(%File).CreateDirectoryChain(located)
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set sc = $$$OK, nl = $char(13, 10), old = ..UTC(40)
    Try {
        Set text = "Class BHFil.Doc Extends %Persistent"_nl_"{"_nl
            _ "Property Def As %Stream.FileCharacter;"_nl
            _ "Property Loc As %Stream.FileBinary(LOCATION = """_located_""");"_nl
            _ "Property Old As %Library.FileCharacterStream;"_nl_"}"
        $$$ThrowOnError(..Compile("BHFil.Doc", text))
        $$$ThrowOnError(..Compile("BHFil.Body", "Class BHFil.Body Extends Ens.Request"_nl_"{"_nl_"Property File As %Stream.FileCharacter;"_nl_"}"))

        // referenced, and old
        Set doc = ..NewDoc("doc 1", .names)
        For role = "default", "located", "old" {
            Set ..Ids("referenced", role) = names(role)
        }
        // orphans: the files of a document whose data is gone, and a file stream saved on its own
        Set doc = ..NewDoc("doc 2", .names), id = doc.%Id()
        Kill doc
        Kill ^BHFil.DocD(id)
        For role = "default", "located", "old" {
            Set ..Ids("orphan", role) = names(role)
        }
        Set lone = ##class(%Stream.FileCharacter).%New()
        Do lone.Write("lone")
        $$$ThrowOnError(lone.%Save())
        Set ..Ids("orphan", "lone") = ..Name(lone)
        Do ..MakeOld(lone.Filename)
        // a missing file: the reference stays, the file goes
        Set doc = $classmethod("BHFil.Doc", "%New")
        Do doc.Def.Write("missing")
        $$$ThrowOnError(doc.%Save())
        Set ..Ids("missing") = ..Name(doc.Def), path = doc.Def.Filename
        Kill doc
        $$$ThrowOnError(##class(%File).Delete(path) || $$$ERROR($$$GeneralError, "cannot delete "_path))
        // a file stream that is a message body
        Set body = ##class(%Stream.FileCharacter).%New()
        Do body.Write("a message body")
        $$$ThrowOnError(body.%Save())
        Set ..Ids("referenced", "message body") = ..Name(body)
        Do ..MakeOld(body.Filename)
        Do ..Header("%Stream.FileCharacter", body.%Id(), old)
        // message bodies with a file: one with a header, one without
        For role = "referenced", "orphan" {
            Set message = $classmethod("BHFil.Body", "%New")
            Do message.File.Write("content "_role)
            $$$ThrowOnError(message.%Save())
            Set ..Ids("body", role) = message.%Id()
            Set:role="referenced" ..Ids("referenced", "body file") = ..Name(message.File)
            Set:role="orphan" ..Ids("orphan", "body") = ..Name(message.File)
        }
        Do ..Header("BHFil.Body", ..Ids("body", "referenced"), old)
        Set ..Ids("counter") = $get(^Ens.MessageBodyD)
        // too young to tell
        Set doc = $classmethod("BHFil.Doc", "%New")
        Do doc.Def.Write("young")
        $$$ThrowOnError(doc.%Save())
        Set id = doc.%Id()
        Kill doc
        Kill ^BHFil.DocD(id)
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

Method Header(class As %String, bodyId As %String, time As %String) As %String [ Private ]
{
    Set header = ##class(Ens.MessageHeader).%New()
    Set header.MessageBodyClassName = class
    Set header.MessageBodyId = bodyId
    Set header.SessionId = 1
    Set header.SourceConfigName = "BHUnit", header.TargetConfigName = "BHUnit"
    Set header.TimeCreated = time
    $$$ThrowOnError(header.%Save())
    Quit header.%Id()
}

ClassMethod UTC(days As %Integer) As %String [ Private ]
{
    Set now = $ztimestamp
    Quit $zdatetime(($piece(now, ",") - days) _ "," _ ($piece(now, ",", 2) \ 1), 3)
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
