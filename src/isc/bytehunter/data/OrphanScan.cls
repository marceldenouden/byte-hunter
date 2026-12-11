/// One run of the orphan scan. Its findings and their candidates are deleted along with it.
Class isc.bytehunter.data.OrphanScan Extends %Persistent
{

Property StartTime As %TimeStamp [ InitialExpression = {$zdatetime($horolog,3)} ];

Property EndTime As %TimeStamp;

Property Status As %String(VALUELIST = ",queued,running,completed,failed,cancelled") [ InitialExpression = "queued" ];

/// Percentage 0-100
Property Progress As %Integer [ InitialExpression = 0 ];

Property ProgressText As %String(MAXLEN = 500);

/// Error text when Status = failed
Property Message As %String(MAXLEN = "");

Property JobId As %String;

/// Data must be at least this many days old to count as an orphan: 7, 31, 180 or 365
Property MinAgeDays As %Integer [ Required ];

/// Local time: candidates must be proven to exist at or before it
Property Cutoff As %TimeStamp;

/// Namespaces whose data was judged, comma separated. References are read from all namespaces.
Property Namespaces As %String(MAXLEN = "");

/// Analyzers that ran, comma separated
Property Analyzers As %String(MAXLEN = 500);

/// Snapshot whose class statistics give the size estimates
Property Snapshot As %Integer;

/// Set by Cancel; the scan stops at its next check
Property CancelRequested As %Boolean [ InitialExpression = 0 ];

Index StartTimeIdx On StartTime;

Index StatusIdx On Status [ Type = bitmap ];

/// Candidate lists: ^isc.bytehunter.Orphans(scan, finding, key) = bytes
Parameter CANDIDATES = "^isc.bytehunter.Orphans";

ClassMethod %OnDelete(oid As %ObjectIdentity) As %Status [ Private, ServerOnly = 1 ]
{
    Set id = $$$oidPrimary(oid)
    Kill @..#CANDIDATES@(id)
    Set statement = ##class(isc.bytehunter.SQL).Prepare("DELETE %NOLOCK FROM isc_bytehunter_data.OrphanFinding WHERE Scan = ?")
    Set rs = statement.%Execute(id)
    Quit:rs.%SQLCODE<0 $$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)
    Quit $$$OK
}

/// Delete orphan scans that started more than <var>days</var> days ago. Returns the number deleted.
ClassMethod Purge(days As %Integer) As %Integer
{
    Set cutoff = $zdatetime($horolog - days, 3), count = 0
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID FROM isc_bytehunter_data.OrphanScan WHERE StartTime < ? AND Status <> 'running'", cutoff)
    While rs.%Next() {
        Set:$$$ISOK(..%DeleteId(rs.ID)) count = count + 1
    }
    Quit count
}

}
