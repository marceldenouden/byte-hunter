/// One deletion of the orphans of a finding, or a check of them (CheckOnly). Kept apart from the orphan
/// scan, which is purged after OrphanRetentionDays: this is the record of what byte-hunter deleted.
/// What happened to each candidate is in ^isc.bytehunter.Deleted(deletion, key) = $lb(result, bytes, detail),
/// result "deleted", "would delete" (check only) or "skipped" (detail: why), and for deleted keys with an
/// export, detail is the export file; a candidate that went with another (the batch of an HL7 message) has
/// that one's key as fourth element.
/// <p>New properties go at the end. The class has no Storage block, so IRIS stores the properties in the order
/// they are declared here: a property inserted in between shifts all fields after it, and existing records
/// are read wrong (0.16.0 and 0.19.0 did; UpgradeLayout repairs those). tests.StorageLayout checks the order.</p>
Class isc.bytehunter.data.Deletion Extends %Persistent
{

/// The finding and its scan, as IDs: they are purged before this record is
Property Finding As %String [ Required ];

Property Scan As %String;

Property Analyzer As %String(MAXLEN = 100);

Property Kind As %String(MAXLEN = 100);

Property Target As %String(MAXLEN = 500);

Property Namespace As %String(MAXLEN = 200);

Property Database As %String(MAXLEN = 200);

/// Who asked for it
Property Username As %String(MAXLEN = 160) [ InitialExpression = {$username} ];

Property StartTime As %TimeStamp [ InitialExpression = {$zdatetime($horolog,3)} ];

Property EndTime As %TimeStamp;

/// restored: everything it deleted was put back from the exports (see Restored)
Property Status As %String(VALUELIST = ",queued,running,completed,failed,cancelled,restored") [ InitialExpression = "queued" ];

/// Only check the candidates, delete nothing
Property CheckOnly As %Boolean [ InitialExpression = 0 ];

/// Export each candidate before deleting it
Property Export As %Boolean [ InitialExpression = 1 ];

/// Folder of the exports
Property ExportFolder As %String(MAXLEN = 1000);


/// Candidates deleted (or that would be, for a check)
Property Deleted As %Integer [ InitialExpression = 0 ];

/// Candidates that no longer passed the check
Property Skipped As %Integer [ InitialExpression = 0 ];

/// Size of the deleted candidates, as the scan measured or estimated it
Property Bytes As %Integer [ InitialExpression = 0 ];

/// Percentage 0-100
Property Progress As %Integer [ InitialExpression = 0 ];

Property ProgressText As %String(MAXLEN = 500);

/// Error text when Status = failed
Property Message As %String(MAXLEN = "");

Property JobId As %String;

/// Set by Cancel; the deletion stops at its next check
Property CancelRequested As %Boolean [ InitialExpression = 0 ];

/// When everything it deleted was put back, and by whom
Property Restored As %TimeStamp;

Property RestoredBy As %String(MAXLEN = 160);

/// Written to the IRIS audit log (false when auditing or the ByteHunter/Cleanup/Delete event is off)
Property Audited As %Boolean [ InitialExpression = 0 ];

/// Size of its export files on disk
Property ExportBytes As %Integer [ InitialExpression = 0 ];

/// When its exports were deleted (by hand, or by the daily task: CleanupExportRetentionDays), and by whom;
/// it can no longer be restored after that
Property ExportsRemoved As %TimeStamp;

Property ExportsRemovedBy As %String(MAXLEN = 160);

Index FindingIdx On Finding;

Index StartTimeIdx On StartTime;

/// ^isc.bytehunter.Deleted(deletion, key) = $lb(result, bytes, detail)
Parameter KEYS = "^isc.bytehunter.Deleted";

/// ^isc.bytehunter.Restored(deletion, export file): written by 0.25.1 to 0.25.4 (a restore tried again skipped
/// these files); no longer used, as a restore now checks every file again. Removed with its deletion.
Parameter RESTORED = "^isc.bytehunter.Restored";

ClassMethod %OnDelete(oid As %ObjectIdentity) As %Status [ Private, ServerOnly = 1 ]
{
    Kill @..#KEYS@($$$oidPrimary(oid)), @..#RESTORED@($$$oidPrimary(oid))
    Quit $$$OK
}

/// Repair the records written with a property order that shifted (once; ^isc.bytehunter.Config("Layout",
/// "Deletion") = 3 afterwards). The order since 0.19.1 is the one of 0.16.0-0.18.1 with the export fields
/// appended. Records are told apart by their number of fields: 24 for 0.14.0-0.15.0 (without Restored and
/// RestoredBy, which 0.16.0 put before Audited), 26 for 0.16.0-0.18.1 (fine), 29 for 0.19.0 (the export fields
/// after ExportFolder). Returns the number of records repaired.
ClassMethod UpgradeLayout() As %Integer
{
    Quit:$get(^isc.bytehunter.Config("Layout", "Deletion"))>=3 0
    Set storage = ##class(%Dictionary.CompiledStorage).%OpenId(..%ClassName(1)_"||Default")
    Set data = storage.DataLocation, count = 0, id = ""
    For {
        Set id = $order(@data@(id), 1, value)
        Quit:id=""
        Continue:'$listvalid(value)
        Set fields = $listlength(value), new = ""
        If fields = 24 {
            Set new = $list(value, 1, 23) _ $listbuild("", "") _ $list(value, 24, 24)
        } ElseIf fields = 29 {
            Set new = $list(value, 1, 15) _ $list(value, 19, 29) _ $list(value, 16, 18)
        }
        Continue:new=""
        Set @data@(id) = new, count = count + 1
    }
    // the size of the exports of deletions from before 0.19, from their files
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID, ExportFolder FROM isc_bytehunter_data.Deletion WHERE Export = 1 AND CheckOnly = 0 AND ExportBytes IS NULL")
    While rs.%Next() {
        Do ##class(isc.bytehunter.orphans.Cleaner).ExportPaths(rs.ExportFolder, rs.ID, .paths)
        Set (bytes, path) = ""
        For {
            Set path = $order(paths(path))
            Quit:path=""
            Set bytes = bytes + ##class(isc.bytehunter.orphans.Cleaner).ExportSize(path)
        }
        Set deletion = ..%OpenId(rs.ID)
        Continue:'$isobject(deletion)
        Set deletion.ExportBytes = +bytes
        Do deletion.%Save()
    }
    Set ^isc.bytehunter.Config("Layout", "Deletion") = 3
    Quit count
}

/// The latest deletion of a finding that is not a check, "" when there is none
ClassMethod LatestOf(findingId As %String, checks As %Boolean = 0) As %String
{
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT TOP 1 ID FROM isc_bytehunter_data.Deletion WHERE Finding = ?"
        _ $select(checks: "", 1: " AND CheckOnly = 0") _ " ORDER BY ID DESC", findingId)
    Quit $select(rs.%Next(): rs.ID, 1: "")
}

/// Delete the records of deletions that started more than <var>days</var> days ago (0 keeps them all), and
/// their exports: without the record they cannot be restored. A record whose exports could not be deleted
/// stays, so its files are not left behind unknown. Returns the number deleted.
ClassMethod Purge(days As %Integer) As %Integer
{
    Quit:'days 0
    Do ##class(isc.bytehunter.orphans.Cleaner).Reconcile()
    Set cutoff = $zdatetime($horolog - days, 3), count = 0
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID, Export, CheckOnly, ExportsRemoved FROM isc_bytehunter_data.Deletion"
        _ " WHERE StartTime < ? AND Status NOT IN ('running', 'queued')", cutoff)
    While rs.%Next() {
        If rs.Export && 'rs.CheckOnly && (rs.ExportsRemoved = "") {
            Continue:$$$ISERR(##class(isc.bytehunter.orphans.Cleaner).RemoveExports(rs.ID, "task"))
        }
        Set:$$$ISOK(..%DeleteId(rs.ID)) count = count + 1
    }
    Quit count
}

}
