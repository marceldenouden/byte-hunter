/// The deleted-classes analyzer, on a namespace with classes whose fate is known. Two real snapshots:
/// the first is moved to just before the cutoff (31 days), the second is the latest.
/// <ul>
/// <li>BHDel.Gone: deleted before the first snapshot, data kept. Its data and index globals are orphans.</li>
/// <li>BHDel.Young: deleted after the first snapshot: too young to tell.</li>
/// <li>BHDel.Changing: deleted before the first snapshot, but its data global changed since: not proven.</li>
/// <li>BHDel.Moved: still exists, its storage moved to ^BHDel.MovedNewD: ^BHDel.MovedD and I are old storage.</li>
/// <li>^BHDel.NoRegD, ^BHDel.IdxOnlyI and ^ZZQ1.AB2C.1: no registry entry, class-like names and data.</li>
/// <li>BHDel.Live with ^BHDel.LiveC next to it, ^BHDelPlain, ^BHDel.NotDataD (a class-like name without
/// class-like data), ^HS.BHDel.ThingD (a product name) and ^OBJ.SYNC.9 (a system global): not reported.</li>
/// </ul>
Class isc.bytehunter.tests.DeletedClasses Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHDELC";

Parameter DATADB = "BHDELCDATA";

Property ScanId As %String;

/// The snapshot moved before the cutoff, and the latest
Property OldSnapshot As %String;

Property NewSnapshot As %String;

/// Checksum of the test globals before the scan
Property Before As %String;

Method OnBeforeAllTests() As %Status
{
    Set sc = $$$OK
    Try {
        $$$ThrowOnError(..CreateNamespace())
        $$$ThrowOnError(..CreateData())
        Set sc = ##class(isc.bytehunter.API).Scan(.id, {"wait": 1})
        Set ..OldSnapshot = id
        $$$ThrowOnError(sc)
        // ten minutes before the cutoff of a scan with a minimum age of 31 days
        Set now = $horolog, days = now - 31, seconds = $piece(now, ",", 2) \ 1 - 600
        Set:seconds<0 days = days - 1, seconds = seconds + 86400
        Set time = $zdatetime(days _ "," _ seconds, 3)
        &sql(UPDATE isc_bytehunter_data.Snapshot SET StartTime = :time, EndTime = :time WHERE ID = :id)
        $$$ThrowOnError(..ChangeData())
        Set sc = ##class(isc.bytehunter.API).Scan(.id, {"wait": 1})
        Set ..NewSnapshot = id
        $$$ThrowOnError(sc)
        Set ..Before = ..Checksum()
        Set sc = ##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "analyzers": ["deleted-classes"], "wait": 1})
        Set ..ScanId = id
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

Method OnAfterAllTests() As %Status
{
    Do:..ScanId'="" ##class(isc.bytehunter.data.OrphanScan).%DeleteId(..ScanId)
    Do:..OldSnapshot'="" ##class(isc.bytehunter.data.Snapshot).%DeleteId(..OldSnapshot)
    Do:..NewSnapshot'="" ##class(isc.bytehunter.data.Snapshot).%DeleteId(..NewSnapshot)
    Set db = ..#DATADB
    &sql(DELETE FROM isc_bytehunter_data.CounterHistory WHERE Database = :db)
    Quit ..DropNamespace()
}

Method TestScanCompleted()
{
    Set scan = ##class(isc.bytehunter.API).GetOrphanScan(..ScanId)
    Do $$$AssertEquals(scan.status, "completed", "scan completed: "_scan.message)
    Do $$$AssertEquals(scan.snapshot, ..NewSnapshot, "globals from the latest snapshot")
}

/// The registry names the deleted class: high confidence, data and index global, their allocated space
Method TestDeletedClass()
{
    Set finding = ..Finding("deleted-class", "BHDel.Gone")
    Do $$$AssertTrue($isobject(finding), "finding for BHDel.Gone")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.confidence, "high")
    Do $$$AssertEquals(finding.database, ..#DATADB)
    Do $$$AssertEquals(finding.orphans, 2)
    Do $$$AssertEquals(finding.unproven, 0)
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), "^BHDel.GoneD,^BHDel.GoneI")
    Do $$$AssertEquals(finding.bytes, ..Bytes("BHDel.GoneD") + ..Bytes("BHDel.GoneI"), "allocated space")
    Do $$$AssertTrue(finding.sizeExact)
    Do $$$AssertTrue(finding.ageProof [ ("Present without a class, and the same size, in snapshot "_..OldSnapshot), finding.ageProof)
    Do $$$AssertTrue(finding.notes [ "%ExtentMgr.GlobalRegistry", finding.notes)
}

/// Deleted after the old snapshot: a class still stored in its globals then
Method TestTooYoung()
{
    Set finding = ..Finding("deleted-class", "BHDel.Young")
    Do $$$AssertTrue($isobject(finding), "finding for BHDel.Young")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 0)
    Do $$$AssertEquals(finding.unproven, 2)
    Do $$$AssertEquals(finding.bytes, 0, "unproven globals are not counted")
    Do $$$AssertTrue(finding.notes [ "a class still stored in it", finding.notes)
    Do $$$AssertTrue(finding.ageProof [ "Not proven", finding.ageProof)
}

/// Something wrote to the data global since the old snapshot: its unchanged index global is not proven either
Method TestChanged()
{
    Set finding = ..Finding("deleted-class", "BHDel.Changing")
    Do $$$AssertTrue($isobject(finding), "finding for BHDel.Changing")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.confidence, "high")
    Do $$$AssertEquals(finding.orphans, 0)
    Do $$$AssertEquals(finding.unproven, 2)
    Do $$$AssertTrue(finding.notes [ "^BHDel.ChangingD: changed since snapshot", finding.notes)
    Do $$$AssertTrue(finding.notes [ "^BHDel.ChangingI: ^BHDel.ChangingD changed since snapshot", finding.notes)
}

/// Without a registry entry, the name is the only evidence: medium confidence
Method TestNameOnly()
{
    Set finding = ..Finding("deleted-class", "BHDel.NoReg")
    Do $$$AssertTrue($isobject(finding), "finding for BHDel.NoReg")
    If $isobject(finding) {
        Do $$$AssertEquals(finding.confidence, "medium")
        Do $$$AssertEquals(finding.orphans, 1)
        Do $$$AssertTrue(finding.notes [ "default storage", finding.notes)
    }
    Set finding = ..Finding("deleted-class", "^ZZQ1.AB2C.*")
    Do $$$AssertTrue($isobject(finding), "finding for the extent set ^ZZQ1.AB2C")
    If $isobject(finding) {
        Do $$$AssertEquals(finding.confidence, "medium")
        Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), "^ZZQ1.AB2C.1")
    }
    // only an index global, with an index name and nodes below it
    Set finding = ..Finding("deleted-class", "BHDel.IdxOnly")
    Do $$$AssertTrue($isobject(finding), "finding for BHDel.IdxOnly")
    Do:$isobject(finding) $$$AssertEquals(finding.confidence, "medium")
}

/// The class exists, its storage moved: low confidence
Method TestOldStorage()
{
    Set finding = ..Finding("old-storage", "BHDel.Moved")
    Do $$$AssertTrue($isobject(finding), "finding for BHDel.Moved")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.confidence, "low")
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), "^BHDel.MovedD,^BHDel.MovedI")
}

/// Globals a class uses, a counter next to an existing class, and a plain global
Method TestNotReported()
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId).%GetIterator(), all = ""
    While iter.%GetNext(, .finding) {
        Set all = all _ "," _ finding.target
        Set keys = ","_..Join(##class(isc.bytehunter.API).GetCandidates(finding.id, 0))_","
        For global = "^BHDel.LiveD", "^BHDel.LiveC", "^BHDelPlain", "^BHDel.MovedNewD", "^BHDel.NotDataD", "^HS.BHDel.ThingD", "^OBJ.SYNC.9" {
            Do $$$AssertNotTrue(keys [ (","_global_","), global_" is not a candidate of "_finding.target)
        }
    }
    For target = "BHDel.Live", "BHDel.NotData", "HS.BHDel.Thing", "^OBJ.SYNC.*" {
        Do $$$AssertNotTrue((all_",") [ (","_target_","), "no finding for "_target_": "_all)
    }
}

/// With a year as minimum age no snapshot is old enough: nothing proven
Method TestNoOldSnapshot()
{
    Set sc = ##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 365, "namespaces": [(..#NAMESPACE)], "analyzers": ["deleted-classes"], "wait": 1})
    Do $$$AssertStatusOK(sc)
    Set scan = ##class(isc.bytehunter.API).GetOrphanScan(id)
    Do $$$AssertEquals(scan.orphans, 0)
    Do $$$AssertTrue(scan.unproven >= 10, "unproven: "_scan.unproven)
    Set iter = scan.findings.%GetIterator()
    If iter.%GetNext(, .finding) {
        Do $$$AssertTrue(finding.ageProof [ "no snapshot from before", finding.ageProof)
    }
    Do ##class(isc.bytehunter.data.OrphanScan).%DeleteId(id)
}

Method TestReadOnly()
{
    Do $$$AssertEquals(..Checksum(), ..Before, "the analysed globals are unchanged")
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

/// Allocated bytes of a global in the test database
Method Bytes(global As %String) As %Integer [ Private ]
{
    Set dir = ##class(%File).NormalizeDirectory($zconvert(..#DATADB, "L"), $system.Util.ManagerDirectory())
    Do ##class(%GlobalEdit).GetGlobalSize(dir, global, .allocated, , 1)
    Quit allocated * 1048576 \ 1
}

Method Checksum() As %String [ Private ]
{
    Set crc = 0, ns = ..#NAMESPACE
    For global = "BHDel.GoneD", "BHDel.GoneI", "BHDel.YoungD", "BHDel.ChangingD", "BHDel.MovedD", "BHDel.MovedI", "BHDel.NoRegD", "ZZQ1.AB2C.1", "BHDel.LiveC", "BHDelPlain", "BHDel.IdxOnlyI", "BHDel.NotDataD", "HS.BHDel.ThingD", "OBJ.SYNC.9" {
        Set ref = "^|""" _ ns _ """|" _ global
        Set crc = $zcrc(crc _ $get(@ref), 7)
        For {
            Set ref = $query(@ref)
            Quit:ref=""
            Set crc = $zcrc(crc _ ref _ $get(@ref), 7)
        }
    }
    Quit crc
}

/// The classes and globals as they are at the old snapshot
Method CreateData() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set sc = $$$OK
    Try {
        For class = "BHDel.Gone", "BHDel.Young", "BHDel.Changing", "BHDel.Moved", "BHDel.Live" {
            $$$ThrowOnError(..CreateClass(class))
            For i = 1:1:3 {
                Set object = $classmethod(class, "%New")
                Set object.Name = class _ " " _ i
                $$$ThrowOnError(object.%Save())
            }
        }
        $$$ThrowOnError($system.OBJ.Delete("BHDel.Gone,BHDel.Changing", "-d"))
        // move BHDel.Moved to new globals; its old data stays behind
        Set storage = ##class(%Dictionary.StorageDefinition).%OpenId("BHDel.Moved||Default")
        Set storage.DataLocation = "^BHDel.MovedNewD", storage.IdLocation = "^BHDel.MovedNewD"
        Set storage.IndexLocation = "^BHDel.MovedNewI", storage.StreamLocation = "^BHDel.MovedNewS"
        $$$ThrowOnError(storage.%Save())
        $$$ThrowOnError($system.OBJ.Compile("BHDel.Moved", "ck-d"))
        Set ^BHDel.NoRegD = 1, ^BHDel.NoRegD(1) = $listbuild("", "left behind")
        Set ^ZZQ1.AB2C.1 = 1, ^ZZQ1.AB2C.1(1) = $listbuild("", "extent set")
        Set ^BHDel.IdxOnlyI("NameIdx", " LEFT", 1) = ""
        Set ^BHDel.NotDataD = 5, ^BHDel.NotDataD(1) = "not a list"
        Set ^HS.BHDel.ThingD = 1, ^HS.BHDel.ThingD(1) = $listbuild("", "product name")
        Set ^OBJ.SYNC.9 = 1, ^OBJ.SYNC.9(0) = $listbuild(1, "sync")
        Set ^BHDel.LiveC("counter") = 5
        Set ^BHDelPlain(1) = "not class storage"
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

/// After the old snapshot: delete BHDel.Young, and write to the data of the deleted BHDel.Changing
Method ChangeData() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    For i = 10:1:40 {
        Set ^BHDel.ChangingD(i) = $listbuild("", $translate($justify("", 3000), " ", "x"))
    }
    Quit $system.OBJ.Delete("BHDel.Young", "-d")
}

/// A persistent class with a Name property and an index on it
Method CreateClass(name As %String) As %Status [ Private ]
{
    Set definition = ##class(%Dictionary.ClassDefinition).%New()
    Set definition.Name = name, definition.Super = "%Persistent", definition.ProcedureBlock = 1
    Set property = ##class(%Dictionary.PropertyDefinition).%New()
    Set property.Name = "Name", property.Type = "%String"
    Do definition.Properties.Insert(property)
    Set index = ##class(%Dictionary.IndexDefinition).%New()
    Set index.Name = "NameIdx", index.Properties = "Name"
    Do definition.Indices.Insert(index)
    Set sc = definition.%Save()
    Quit:$$$ISERR(sc) sc
    Quit $system.OBJ.Compile(name, "ck-d")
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
