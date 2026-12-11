/// The dstime analyzer, on a namespace with DSTIME = AUTO classes whose fate is known:
/// <ul>
/// <li>BHDst.Cubed: a cube is based on it, so its pending changes are processed: not reported.</li>
/// <li>BHDst.NoCube: no cube. BHDst.Gone: the class was deleted, its entries stay.</li>
/// <li>BHDst.Mapped: no cube, and a subscript mapping keeps its entries in a second database.</li>
/// </ul>
Class isc.bytehunter.tests.DSTimeOrphans Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHDST";

Parameter DATADB = "BHDSTDATA";

/// Where the subscript mapping puts ^OBJ.DSTIME("BHDst.Mapped")
Parameter MAPDB = "BHDSTMAP";

Property ScanId As %String;

Property SnapshotId As %String;

Property Before As %String;

Method OnBeforeAllTests() As %Status
{
    Set sc = $$$OK
    Try {
        $$$ThrowOnError(..CreateNamespace())
        $$$ThrowOnError(..CreateData())
        // a snapshot, for the size of ^OBJ.DSTIME in each database
        Set sc = ##class(isc.bytehunter.API).Scan(.id, {"wait": 1})
        Set ..SnapshotId = id
        $$$ThrowOnError(sc)
        Set ..Before = ..Checksum()
        Set sc = ##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "analyzers": ["dstime"], "wait": 1})
        Set ..ScanId = id
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

Method OnAfterAllTests() As %Status
{
    Do:..ScanId'="" ##class(isc.bytehunter.data.OrphanScan).%DeleteId(..ScanId)
    Do:..SnapshotId'="" ##class(isc.bytehunter.data.Snapshot).%DeleteId(..SnapshotId)
    For db = ..#DATADB, ..#MAPDB {
        &sql(DELETE FROM isc_bytehunter_data.CounterHistory WHERE Database = :db)
    }
    Quit ..DropNamespace()
}

Method TestScanCompleted()
{
    Set scan = ##class(isc.bytehunter.API).GetOrphanScan(..ScanId)
    Do $$$AssertEquals(scan.status, "completed", "scan completed: "_scan.message)
    Do $$$AssertEquals(scan.message, "", "every database judged")
}

/// The class is gone: nothing will process its entries
Method TestDeletedClass()
{
    Set finding = ..Finding("dstime-deleted-class", "BHDst.Gone")
    Do $$$AssertTrue($isobject(finding), "finding for BHDst.Gone")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.confidence, "high")
    Do $$$AssertEquals(finding.database, ..#DATADB)
    Do $$$AssertEquals(finding.orphans, 3)
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), "^OBJ.DSTIME(""BHDst.Gone"")")
}

/// No cube is based on the class; the size is an estimate from the snapshot
Method TestNoCube()
{
    Set finding = ..Finding("dstime-no-cube", "BHDst.NoCube")
    Do $$$AssertTrue($isobject(finding), "finding for BHDst.NoCube")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.confidence, "medium")
    Do $$$AssertEquals(finding.orphans, 3)
    Do $$$AssertTrue(finding.bytes > 0, "estimated size: "_finding.bytes)
    Do $$$AssertNotTrue(finding.sizeExact, "an estimate")
    Do $$$AssertTrue(finding.notes [ ("snapshot "_..SnapshotId), finding.notes)
}

/// Counted in the database the subscript mapping puts the class's entries in
Method TestMappedDatabase()
{
    Set finding = ..Finding("dstime-no-cube", "BHDst.Mapped")
    Do $$$AssertTrue($isobject(finding), "finding for BHDst.Mapped")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.database, ..#MAPDB)
    Do $$$AssertEquals(finding.orphans, 4)
}

/// A cube is based on BHDst.Cubed: not reported
Method TestCubed()
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Do $$$AssertNotTrue(finding.target = "BHDst.Cubed", "no finding for BHDst.Cubed: "_finding.kind)
    }
}

Method TestReadOnly()
{
    Do $$$AssertEquals(..Checksum(), ..Before, "^OBJ.DSTIME is unchanged")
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

Method Checksum() As %String [ Private ]
{
    Set crc = 0, ref = "^|""" _ ..#NAMESPACE _ """|OBJ.DSTIME"
    For {
        Set ref = $query(@ref)
        Quit:ref=""
        Set crc = $zcrc(crc _ ref _ $get(@ref), 7)
    }
    Quit crc
}

Method CreateData() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set sc = $$$OK, nl = $char(13, 10)
    Try {
        For class = "BHDst.Cubed", "BHDst.NoCube", "BHDst.Gone", "BHDst.Mapped" {
            Set text = "Class "_class_" Extends %Persistent"_nl_"{"_nl_"Parameter DSTIME = ""AUTO"";"_nl_"Property Name As %String;"_nl_"}"
            $$$ThrowOnError(..Compile(class, text))
            For i = 1:1:$select(class="BHDst.Mapped": 4, 1: 3) {
                Set object = $classmethod(class, "%New")
                Set object.Name = class _ " " _ i
                $$$ThrowOnError(object.%Save())
            }
        }
        Set text = "Class BHDst.Cube Extends %DeepSee.CubeDefinition [ DependsOn = BHDst.Cubed ]"_nl_"{"_nl
            _ "XData Cube [ XMLNamespace = ""http://www.intersystems.com/deepsee"" ]"_nl_"{"_nl
            _ "<cube xmlns=""http://www.intersystems.com/deepsee"" name=""BHDstCube"" sourceClass=""BHDst.Cubed"">"_nl
            _ "<dimension name=""NameD"" hasAll=""false""><hierarchy name=""H1""><level name=""Name"" sourceProperty=""Name""/></hierarchy></dimension>"_nl
            _ "</cube>"_nl_"}"_nl_"}"
        $$$ThrowOnError(..Compile("BHDst.Cube", text))
        $$$ThrowOnError($system.OBJ.Delete("BHDst.Gone", "-d"))
        $$$ThrowOnError($select($data(^OBJ.DSTIME("BHDst.Gone"))>1: $$$OK, 1: $$$ERROR($$$GeneralError, "no entries for BHDst.Gone")))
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
        For db = ..#DATADB, ..#MAPDB {
            Set dir = ##class(%File).NormalizeDirectory($zconvert(db, "L"), $system.Util.ManagerDirectory())
            $$$ThrowOnError(##class(%File).CreateDirectoryChain(dir) || $$$ERROR($$$GeneralError, "Cannot create "_dir))
            $$$ThrowOnError(##class(SYS.Database).CreateDatabase(dir))
            Kill props
            Set props("Directory") = dir
            $$$ThrowOnError(##class(Config.Databases).Create(db, .props))
        }
        Kill props
        Set props("Globals") = ..#DATADB
        Set props("Routines") = ..#DATADB
        $$$ThrowOnError(##class(Config.Namespaces).Create(..#NAMESPACE, .props))
        Kill props
        Set props("Database") = ..#MAPDB
        $$$ThrowOnError(##class(Config.MapGlobals).Create(..#NAMESPACE, "OBJ.DSTIME(""BHDst.Mapped"")", .props))
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

Method DropNamespace() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = "%SYS"
    Do:##class(Config.MapGlobals).Exists(..#NAMESPACE, "OBJ.DSTIME(""BHDst.Mapped"")") ##class(Config.MapGlobals).Delete(..#NAMESPACE, "OBJ.DSTIME(""BHDst.Mapped"")")
    Do:##class(Config.Namespaces).Exists(..#NAMESPACE) ##class(Config.Namespaces).Delete(..#NAMESPACE)
    For db = ..#DATADB, ..#MAPDB {
        Kill props
        Continue:'##class(Config.Databases).Get(db, .props)
        Set dir = props("Directory")
        Do ##class(Config.Databases).Delete(db)
        Do ##class(SYS.Database).DismountDatabase(dir)
        Do ##class(SYS.Database).DeleteDatabase(dir)
        Do ##class(%File).RemoveDirectoryTree(dir)
    }
    Quit $$$OK
}

}
