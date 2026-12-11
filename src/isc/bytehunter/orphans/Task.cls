/// Task Manager task that runs an orphan scan (read-only) and removes orphan scans older than the
/// retention period. Create it with isc.bytehunter.API.Schedule("orphans", ...) or in the portal.
Class isc.bytehunter.orphans.Task Extends %SYS.Task.Definition
{

Parameter TaskName = "Byte Hunter orphan scan";

/// Only data older than this counts as an orphan
Property MinAgeDays As %Integer(DISPLAYLIST = ",a week,a month,half a year,a year", VALUELIST = ",7,31,180,365") [ InitialExpression = 31 ];

/// Namespaces to judge, comma separated; empty for all
Property Namespaces As %String(MAXLEN = 2000);

/// Analyzers to run, comma separated; empty for all
Property Analyzers As %String(MAXLEN = 500);

/// Delete orphan scans older than this many days, 0 keeps everything. Empty uses the OrphanRetentionDays setting.
Property RetentionDays As %Integer;

Method OnTask() As %Status
{
    Set sc = ##class(isc.bytehunter.orphans.Scanner).Run(..MinAgeDays, ..Namespaces, ..Analyzers)
    Quit:$$$ISERR(sc) sc
    Set days = $select(..RetentionDays'="": ..RetentionDays, 1: ##class(isc.bytehunter.Config).Get("OrphanRetentionDays"))
    Do:days>0 ##class(isc.bytehunter.data.OrphanScan).Purge(days)
    Quit $$$OK
}

}
