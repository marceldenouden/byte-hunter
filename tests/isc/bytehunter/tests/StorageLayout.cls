/// The stored field order of every data class. The classes have no Storage block, so IRIS stores properties in
/// the order they are declared: a property inserted in between shifts every field after it, and records written
/// by an earlier version are read wrong (the deletion records in 0.16.0 and 0.19.0). New properties go at the end;
/// then add them at the end of the list here too.
Class isc.bytehunter.tests.StorageLayout Extends %UnitTest.TestCase
{

Method TestFieldOrder()
{
    Set expected("isc.bytehunter.data.ClassStat") = "%%CLASSNAME,Snapshot,Namespace,ClassName,Category,IsSystem,GlobalCount,AllocatedMB,UsedMB,ObjectCount,CountMethod"
    Set expected("isc.bytehunter.data.CounterHistory") = "%%CLASSNAME,Database,Location,Kind,ClassName,Namespace,ReadAt,Value,Snapshot"
    Set expected("isc.bytehunter.data.DatabaseStat") = "%%CLASSNAME,Snapshot,Name,Directory,SizeMB,MaxSizeMB,FreeMB,ExpansionMB,BlockSize,AllocatedMB,UsedMB,GlobalCount,Mounted,ReadOnly,IsSystem,IsRemote,Error,StreamFolder,StreamMB,StreamFiles"
    Set expected("isc.bytehunter.data.Deletion") = "%%CLASSNAME,Finding,Scan,Analyzer,Kind,Target,Namespace,Database,Username,StartTime,EndTime,Status,CheckOnly,Export,ExportFolder,Deleted,Skipped,Bytes,Progress,ProgressText,Message,JobId,CancelRequested,Restored,RestoredBy,Audited,ExportBytes,ExportsRemoved,ExportsRemovedBy"
    Set expected("isc.bytehunter.data.GlobalStat") = "%%CLASSNAME,Snapshot,Database,Name,AllocatedMB,UsedMB"
    Set expected("isc.bytehunter.data.NamespaceDatabase") = "%%CLASSNAME,Snapshot,Namespace,Database,Roles,IsSystem,GlobalCount,AllocatedMB,UsedMB,SharedVariant"
    Set expected("isc.bytehunter.data.NamespaceGlobal") = "%%CLASSNAME,Snapshot,Namespace,Database,GlobalName,AllocatedMB,UsedMB,ClassName,ClassCount,Category,IsSystem,SubscriptMapped"
    Set expected("isc.bytehunter.data.OrphanFinding") = "%%CLASSNAME,Scan,Analyzer,Kind,Namespace,Database,Target,Orphans,Unproven,Bytes,SizeExact,Confidence,AgeProof,Notes"
    Set expected("isc.bytehunter.data.OrphanScan") = "%%CLASSNAME,StartTime,EndTime,Status,Progress,ProgressText,Message,JobId,MinAgeDays,Cutoff,Namespaces,Analyzers,Snapshot,CancelRequested"
    Set expected("isc.bytehunter.data.SharedGlobal") = "%%CLASSNAME,Snapshot,Database,Variant,GlobalName,AllocatedMB,UsedMB,ClassName,ClassCount,Category,IsSystem,SubscriptMapped"
    Set expected("isc.bytehunter.data.Snapshot") = "%%CLASSNAME,StartTime,EndTime,Status,Mode,Progress,ProgressText,Message,JobId,Host,Instance,IRISVersion,DatabaseCount,NamespaceCount,TotalFileMB,TotalFreeMB,TotalAllocatedMB"
    Set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM %Dictionary.CompiledClass WHERE ID %STARTSWITH 'isc.bytehunter.data.' AND ClassType = 'persistent' ORDER BY ID")
    While rs.%Next() {
        Set class = rs.ID
        Do $$$AssertTrue($data(expected(class)), class_" is in this test")
        Continue:'$data(expected(class))
        Do $$$AssertEquals(..Fields(class), expected(class), class_": fields in the stored order")
        Kill expected(class)
    }
    Do $$$AssertEquals($order(expected("")), "", "no class missing")
}

/// The stored fields of a class's default storage, in slot order
ClassMethod Fields(class As %String) As %String [ Private ]
{
    Set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT v.Name, v.Value, d.Name AS Node FROM %Dictionary.CompiledStorageDataValue v"
        _ " JOIN %Dictionary.CompiledStorageData d ON v.parent = d.ID WHERE d.parent = ?", class_"||Default")
    While rs.%Next() {
        Set slots(rs.Node, +rs.Name) = rs.Value
    }
    Set (list, node) = ""
    For {
        Set node = $order(slots(node))
        Quit:node=""
        Set n = ""
        For {
            Set n = $order(slots(node, n), 1, value)
            Quit:n=""
            Set list = list _ $select(list="": "", 1: ",") _ value
        }
    }
    Quit list
}

}
