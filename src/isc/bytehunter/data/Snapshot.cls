/// One disk usage scan of the instance. The detail rows (databases, globals,
/// namespace views) reference the snapshot and are deleted along with it.
Class isc.bytehunter.data.Snapshot Extends %Persistent
{

Property StartTime As %TimeStamp [ InitialExpression = {$zdatetime($horolog,3)} ];

Property EndTime As %TimeStamp;

Property Status As %String(VALUELIST = ",queued,running,completed,failed") [ InitialExpression = "queued" ];

/// fast: allocated size only (block counts). exact: full scan, also reports used size.
Property Mode As %String(VALUELIST = ",fast,exact") [ InitialExpression = "fast" ];

/// Percentage 0-100
Property Progress As %Integer [ InitialExpression = 0 ];

Property ProgressText As %String(MAXLEN = 500);

/// Error text when Status = failed
Property Message As %String(MAXLEN = "");

Property JobId As %String;

Property Host As %String(MAXLEN = 200);

Property Instance As %String(MAXLEN = 200);

Property IRISVersion As %String(MAXLEN = 500);

Property DatabaseCount As %Integer;

Property NamespaceCount As %Integer;

/// Sum of database file sizes
Property TotalFileMB As %Numeric(SCALE = 3);

/// Sum of free space inside the database files
Property TotalFreeMB As %Numeric(SCALE = 3);

/// Sum of space allocated to globals
Property TotalAllocatedMB As %Numeric(SCALE = 3);

Index StartTimeIdx On StartTime;

Index StatusIdx On Status [ Type = bitmap ];

/// Delete the detail rows that belong to this snapshot
/// Tables holding the detail rows of a snapshot
Parameter DETAILTABLES = "ClassStat,NamespaceGlobal,SharedGlobal,NamespaceDatabase,GlobalStat,DatabaseStat";

ClassMethod %OnDelete(oid As %ObjectIdentity) As %Status [ Private, ServerOnly = 1 ]
{
    Quit ..DeleteRows($$$oidPrimary(oid))
}

/// Delete the detail rows stored under snapshot <var>id</var>
ClassMethod DeleteRows(id As %String) As %Status
{
    Quit ..DeleteWhere("Snapshot = ?", id)
}

/// Delete detail rows whose snapshot no longer exists. They are left behind when the snapshot
/// table is reset without its detail tables; a new snapshot reusing the ID would then collide
/// with them. Returns the number of rows deleted in <var>count</var>.
ClassMethod DeleteOrphanRows(Output count As %Integer) As %Status
{
    Quit ..DeleteWhere("Snapshot NOT IN (SELECT ID FROM isc_bytehunter_data.Snapshot)", , .count)
}

ClassMethod DeleteWhere(condition As %String, id As %String = "", Output count As %Integer) As %Status [ Private ]
{
    Set count = 0
    Set tables = ..#DETAILTABLES
    For i = 1:1:$length(tables, ",") {
        Set statement = ##class(isc.bytehunter.SQL).Prepare("DELETE %NOLOCK FROM isc_bytehunter_data."_$piece(tables, ",", i)_" WHERE "_condition)
        Set rs = $select(id'="": statement.%Execute(id), 1: statement.%Execute())
        If rs.%SQLCODE < 0 {
            Return $$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)
        }
        Set count = count + rs.%ROWCOUNT
    }
    Quit $$$OK
}

/// Delete snapshots that started more than <var>days</var> days ago.
/// Returns the number of snapshots deleted.
ClassMethod Purge(days As %Integer) As %Integer
{
    Set cutoff = $zdatetime($horolog - days, 3)
    Set count = 0
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID FROM isc_bytehunter_data.Snapshot WHERE StartTime < ? AND Status <> 'running'", cutoff)
    While rs.%Next() {
        If $$$ISOK(..%DeleteId(rs.ID)) {
            Set count = count + 1
        }
    }
    Do ..DeleteOrphanRows()
    Quit count
}

/// ID of the most recent completed snapshot, or "" when there is none
ClassMethod LatestId() As %String
{
    &sql(SELECT TOP 1 ID INTO :id FROM isc_bytehunter_data.Snapshot WHERE Status = 'completed' ORDER BY StartTime DESC, ID DESC)
    Quit $select(SQLCODE=0: id, 1: "")
}

}
