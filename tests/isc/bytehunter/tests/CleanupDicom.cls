/// Deleting DICOM documents (Byte Killer step 6), on an interop namespace whose documents are known. The documents
/// are made here: a document built with SetValueAt, written as a DICOM file, and read back with CreateFromDicomFile,
/// which gives each its own FixedDataSet (with a file), PixelData file and data in ^EnsDICOM.Data. Ages come from an
/// old header: a document below the highest body ID of a header from 40 days ago is old.
/// <ul>
/// <li>D1: no header, its own data: deleted with all of it, and put back.</li>
/// <li>R has a header; S is a shallow clone of R without one: S shares all of R's data, so S stays.</li>
/// <li>A and its shallow clone B: no headers, sharing their data: both go, and both come back.</li>
/// <li>Z has a header, saved last: the age proof.</li>
/// <li>Two documents built in memory and never saved leave their data in ^EnsDICOM.Data: an old one (the counter
/// history says its key existed 40 days ago) and a young one, made after that.</li>
/// </ul>
Class isc.bytehunter.tests.CleanupDicom Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHCLND";

Parameter DATADB = "BHCLNDDATA";

Property ScanId As %String;

/// IDs by role
Property Ids As %String [ MultiDimensional ];

/// Settings before the tests, put back after
Property Saved As %String [ MultiDimensional ];

/// Why the tests cannot run here, "" when they can: the DICOM classes come with IRIS for Health, not plain IRIS
Property Skip As %String;

Method OnBeforeAllTests() As %Status
{
    Set sc = $$$OK
    Try {
        For name = "CleanupEnabled", "CleanupExportFolder" {
            Set ..Saved(name) = $get(^isc.bytehunter.Config(name)), ..Saved(name, "set") = $data(^isc.bytehunter.Config(name))
        }
        $$$ThrowOnError(..CreateNamespace())
        If '..HasDicom() {
            Set ..Skip = "no DICOM classes (EnsLib.DICOM) on this instance: they come with IRIS for Health"
            Quit
        }
        $$$ThrowOnError(..CreateData())
        // the DICOM data counter as it was after the old leak, recorded as 40 days ago
        Set db = ..#DATADB, time = $zdatetime($horolog - 40, 3), value = ..Ids("counter")
        &sql(INSERT INTO isc_bytehunter_data.CounterHistory (Database, Location, Kind, ReadAt, Value) VALUES (:db, '^EnsDICOM.Data', 'dicom', :time, :value))
        $$$ThrowOnError($select(SQLCODE=0: $$$OK, 1: $$$ERROR($$$SQLError, SQLCODE, $get(%msg))))
        $$$ThrowOnError(##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "analyzers": ["interop", "dicom-data"], "wait": 1}))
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
    For name = "CleanupEnabled", "CleanupExportFolder" {
        If ..Saved(name, "set") {
            Set ^isc.bytehunter.Config(name) = ..Saved(name)
        } Else {
            Kill ^isc.bytehunter.Config(name)
        }
    }
    Quit ..DropNamespace()
}

/// D1, A and B go with their data sets, files and data; S stays as it shares R's; then everything comes back
Method TestDeleteAndRestore()
{
    If ..Skip '= "" {
        Do $$$LogMessage("Skipped: "_..Skip)
        Quit
    }
    Set finding = ..Finding("body-without-header", "EnsLib.DICOM.Document")
    Do $$$AssertTrue($isobject(finding), "finding for EnsLib.DICOM.Document")
    Quit:'$isobject(finding)
    Do $$$AssertTrue(finding.deletable, "deletable: "_finding.notDeletable)
    Do $$$AssertEquals(finding.orphans, 4, "D1, S, A and B")
    // DICOM pads values of odd length with a space: compare with what each reads now
    For role = "D1", "R", "S", "A", "B" {
        Set parts(role) = ..Parts(..Ids(role)), patient(role) = ..Patient(..Ids(role))
    }
    Do $$$AssertEquals($zstrip(patient("D1"), ">W"), "BHTEST^D1", "D1 reads its patient name")
    // a shallow clone shares everything
    Do $$$AssertEquals($list(parts("S"), 1), $list(parts("R"), 1), "S shares R's FixedDataSet")
    Do $$$AssertEquals($list(parts("B"), 1), $list(parts("A"), 1), "B shares A's FixedDataSet")

    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding.id, {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertEquals(deletion.deleted, 3, "D1, A and B")
    Do $$$AssertEquals(deletion.skipped, 1, "S")
    Set reason = $listget(^isc.bytehunter.Deleted(id, ..Ids("S")), 3)
    Do $$$AssertTrue(reason [ ("document "_..Ids("R")), "S kept: "_reason)
    For role = "D1", "A", "B" {
        Do $$$AssertNotTrue(..Exists(..Ids(role)), role_" deleted")
        Do $$$AssertEquals(..Present(parts(role)), "", role_": its data set, files and data gone")
    }
    Do $$$AssertTrue(..Exists(..Ids("R")) && ..Exists(..Ids("S")), "R and S still there")
    Do $$$AssertEquals(..Present(parts("R")), "fixed,file,keys", "R keeps its data set, file and data")
    Do $$$AssertEquals(..Patient(..Ids("R")), patient("R"), "R reads as before")

    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
    Do $$$AssertEquals(##class(isc.bytehunter.API).GetDeletion(id).status, "restored")
    For role = "D1", "A", "B" {
        Do $$$AssertTrue(..Exists(..Ids(role)), role_" back")
        Do $$$AssertEquals(..Present(parts(role)), "fixed,file,keys", role_": its data set, file and data back")
    }
    For role = "D1", "A", "B" {
        Do $$$AssertEquals(..Patient(..Ids(role)), patient(role), role_" reads as before")
    }
    Do $$$AssertEquals($zstrip(patient("B"), ">W"), "BHTEST^A", "B is A's clone")
}

/// The data of a document never saved: the old leak is an orphan, the young one unproven; deleted and put back
Method TestDicomData()
{
    If ..Skip '= "" {
        Do $$$LogMessage("Skipped: "_..Skip)
        Quit
    }
    Set finding = ..Finding("dicom-data-without-document", "^EnsDICOM.Data")
    Do $$$AssertTrue($isobject(finding), "finding for ^EnsDICOM.Data")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 1, "the old leak")
    Do $$$AssertEquals(finding.unproven, 1, "the young leak")
    Do $$$AssertTrue(finding.deletable, "deletable: "_finding.notDeletable)
    Set old = ..Ids("leak", "old"), young = ..Ids("leak", "young")
    Set before = ..Data(old)
    Do $$$AssertTrue(before [ "BHTEST^LEAK", "the old leak holds its data")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphans(.id, finding.id, {"confirm": "yes"}))
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Do $$$AssertEquals(deletion.status, "completed", deletion.message)
    Do $$$AssertEquals(deletion.deleted, 1)
    Do $$$AssertEquals(..Data(old), "", "the old leak deleted")
    Do $$$AssertTrue(..Data(young) '= "", "the young leak still there")
    Do $$$AssertEquals(..Present(..Parts(..Ids("R"))), "fixed,file,keys", "R keeps its data")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).RestoreDeletion(id))
    Do $$$AssertEquals(..Data(old), before, "the old leak back as it was")
}

/// Every node and value below a DICOM data key in the test namespace, "" when it does not exist
Method Data(key As %String) As %String [ Private ]
{
    Set ref = $name(^|..#NAMESPACE|EnsDICOM.Data(key)), list = $get(@ref)
    Quit:$data(@ref)=0 ""
    Set node = ref
    For {
        Set node = $query(@node)
        Quit:(node="")||($qsubscript(node, 1)'=key)
        Set list = list _ "|" _ $piece(node, "(", 2, *) _ "=" _ @node
    }
    Quit list
}

/// A document built in memory and never saved: its data stays in ^EnsDICOM.Data. Returns its key.
ClassMethod Leak(text As %String) As %String [ Private ]
{
    Set doc = ##class(EnsLib.DICOM.Document).%New()
    $$$ThrowOnError(doc.SetValueAt(text, "DataSet.PatientName"))
    Set key = doc.MutableDataSet.Key
    Kill doc
    Quit key
}

/// The test namespace has the DICOM classes
Method HasDicom() As %Boolean [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Quit ##class(%Dictionary.CompiledClass).%ExistsId("EnsLib.DICOM.Document")
}

Method Finding(kind As %String, target As %String) As %DynamicObject [ Private ]
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Return:(finding.kind=kind)&&(finding.target=target) finding
    }
    Quit ""
}

/// $lb(FixedDataSet ID, its file, $lb(data keys)) of a document
Method Parts(id As %String) As %List [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set doc = ##class(EnsLib.DICOM.Document).%OpenId(id)
    Quit $listbuild(doc.FixedDataSet.%Id(), doc.FixedDataSet.FileStream.Filename, $listbuild(doc.MutableDataSet.Key, doc.CommandSet.Key))
}

/// Which parts exist: "fixed", "file" and "keys", comma separated
Method Present(parts As %List) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set list = ""
    Set:##class(EnsLib.DICOM.FixedDataSet).%ExistsId($list(parts, 1)) list = list _ ",fixed"
    Set:##class(%File).Exists($list(parts, 2)) list = list _ ",file"
    Set keys = $list(parts, 3), all = 1, ptr = 0
    While $listnext(keys, ptr, key) {
        Set:'$data(^EnsDICOM.Data(key)) all = 0
    }
    Set:all list = list _ ",keys"
    Quit $extract(list, 2, *)
}

Method Exists(id As %String) As %Boolean [ Private ]
{
    Quit $data(^|..#NAMESPACE|EnsLib.DICOM.DocumentD(id))>0
}

Method Patient(id As %String) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set doc = ##class(EnsLib.DICOM.Document).%OpenId(id)
    Quit:'$isobject(doc) ""
    Quit doc.GetValueAt("DataSet.PatientName")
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
    Set work = ..Folder("work")
    Do ##class(%File).CreateDirectoryChain(work)
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set sc = $$$OK, old = ..UTC(40)
    Try {
        Do ..Dicom("D1", work)
        Set r = ..Dicom("R", work)
        Do ..Header(r.%Id(), old)
        Set s = r.%ConstructClone(0)
        $$$ThrowOnError(s.%Save())
        Set ..Ids("S") = s.%Id()
        Kill r, s
        Set a = ..Dicom("A", work)
        Set b = a.%ConstructClone(0)
        $$$ThrowOnError(b.%Save())
        Set ..Ids("B") = b.%Id()
        Kill a, b
        Set z = ..Dicom("Z", work)
        Do ..Header(z.%Id(), old)
        Kill z
        // data of documents never saved: one old (the counter after it is recorded as 40 days ago), one young
        Set ..Ids("leak", "old") = ..Leak("BHTEST^LEAK")
        Set ..Ids("counter") = $get(^EnsDICOM.Data)
        Set ..Ids("leak", "young") = ..Leak("BHTEST^YOUNG")
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

/// A saved DICOM document read from a DICOM file made for it, its ID in Ids(role)
Method Dicom(role As %String, work As %String) As %RegisteredObject [ Private ]
{
    Set doc = ##class(EnsLib.DICOM.Document).%New()
    $$$ThrowOnError(doc.SetValueAt("1.2.840.10008.5.1.4.1.1.7", "DataSet.SOPClassUID"))
    $$$ThrowOnError(doc.SetValueAt("1.2.826.0.1.3680043.2.1125."_$random(1000000), "DataSet.SOPInstanceUID"))
    $$$ThrowOnError(doc.SetValueAt("BHTEST^"_role, "DataSet.PatientName"))
    Set file = work _ role _ ".dcm"
    $$$ThrowOnError(##class(EnsLib.DICOM.File).CreateFromDocument(doc, .dicom))
    $$$ThrowOnError(dicom.Save(file))
    // the document built in memory keeps data in ^EnsDICOM.Data: not part of the test
    Set key = doc.MutableDataSet.Key, command = doc.CommandSet.Key
    Kill doc, dicom
    Kill:key'="" ^EnsDICOM.Data(key)
    Kill:command'="" ^EnsDICOM.Data(command)
    $$$ThrowOnError(##class(EnsLib.DICOM.Document).CreateFromDicomFile(file, .document))
    $$$ThrowOnError(document.%Save())
    Set ..Ids(role) = document.%Id()
    Do ##class(%File).Delete(file)
    Quit document
}

/// Save a header for a document, created at <var>time</var> (UTC), in session 1
Method Header(bodyId As %String, time As %String) [ Private ]
{
    Set header = ##class(Ens.MessageHeader).%New()
    Set header.MessageBodyClassName = "EnsLib.DICOM.Document", header.MessageBodyId = bodyId, header.SessionId = 1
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
