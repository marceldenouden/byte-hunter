/// Task Manager task that takes a snapshot and removes snapshots older than the retention period,
/// counter history older than CounterRetentionDays, and orphan scans older than OrphanRetentionDays.
/// <example>
/// do ##class(isc.bytehunter.Task).Schedule()   ; daily at 02:00 in the current namespace
/// </example>
Class isc.bytehunter.Task Extends %SYS.Task.Definition
{

Parameter TaskName = "Byte Hunter disk usage scan";

/// fast or exact
Property Mode As %String(DISPLAYLIST = ",fast,exact", VALUELIST = ",fast,exact") [ InitialExpression = "fast" ];

/// Delete snapshots older than this many days, 0 keeps everything. Empty uses the RetentionDays setting.
Property RetentionDays As %Integer;

Method OnTask() As %Status
{
    Set sc = ##class(isc.bytehunter.Collector).Run(..Mode)
    Quit:$$$ISERR(sc) sc
    Set days = $select(..RetentionDays'="": ..RetentionDays, 1: ##class(isc.bytehunter.Config).Get("RetentionDays"))
    Do:days>0 ##class(isc.bytehunter.data.Snapshot).Purge(days)
    Set days = ##class(isc.bytehunter.Config).Get("CounterRetentionDays")
    Do:days>0 ##class(isc.bytehunter.data.CounterHistory).Purge(days)
    // also orphan scans run by hand, which no orphan task may ever clean up
    Set days = ##class(isc.bytehunter.Config).Get("OrphanRetentionDays")
    Do:days>0 ##class(isc.bytehunter.data.OrphanScan).Purge(days)
    // the records of deletions outlive their orphan scans: kept unless DeletionRetentionDays is set; their exports
    // unless CleanupExportRetentionDays is
    Do ##class(isc.bytehunter.orphans.Cleaner).PurgeExports(##class(isc.bytehunter.Config).Get("CleanupExportRetentionDays"))
    Do ##class(isc.bytehunter.data.Deletion).Purge(##class(isc.bytehunter.Config).Get("DeletionRetentionDays"))
    Quit $$$OK
}

/// Create a daily task in the current namespace, running at <var>time</var> (hh:mm).
/// isc.bytehunter.API.Schedule also does weekly tasks and orphan scans.
ClassMethod Schedule(time As %String = "02:00", mode As %String = "fast", Output taskId As %String) As %Status
{
    Quit ##class(isc.bytehunter.API).Schedule("scan", {"frequency": "daily", "time": (time), "mode": (mode)}, .taskId)
}

}
