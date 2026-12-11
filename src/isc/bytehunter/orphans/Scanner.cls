/// Runs an orphan scan: each analyzer marks what is still referenced and sweeps the storage for
/// what is not, and stores findings and candidates. Read-only: it writes only to byte-hunter's own
/// tables and to process-private globals. Use isc.bytehunter.API to start one.
Class isc.bytehunter.orphans.Scanner Extends %RegisteredObject
{

/// Analyzer names and classes
Parameter ANALYZERS = "interop:isc.bytehunter.orphans.Interop,deleted-classes:isc.bytehunter.orphans.DeletedClasses,global-streams:isc.bytehunter.orphans.GlobalStreams,file-streams:isc.bytehunter.orphans.FileStreams,dstime:isc.bytehunter.orphans.DSTime,dicom-data:isc.bytehunter.orphans.DicomData";

/// Seconds a scan waits for the scan lock, see isc.bytehunter.Collector
Parameter LOCKWAIT = 10;

Property Scan As isc.bytehunter.data.OrphanScan;

Property Verbose As %Boolean [ InitialExpression = 0 ];

/// The stream references, read once for the stream analyzers of this scan (in ^||bh.r)
Property References As isc.bytehunter.orphans.References;

/// Start a scan in a background job and return its id straight away.
/// <var>options</var>: minAgeDays, namespaces (comma separated, "" = all), analyzers ("" = all).
ClassMethod Start(minAgeDays As %Integer, namespaces As %String, analyzers As %String, Output scanId As %String) As %Status
{
    If ..IsRunning() {
        Quit $$$ERROR($$$GeneralError, "An orphan scan is already running")
    }
    Set sc = ..Create(minAgeDays, namespaces, analyzers, .scanId)
    Quit:$$$ISERR(sc) sc
    Job ..Execute(scanId)::5
    If '$test {
        Do ..Fail(scanId, "Could not start background job")
        Quit $$$ERROR($$$GeneralError, "Could not start background job")
    }
    Quit $$$OK
}

/// Run a scan in the current process
ClassMethod Run(minAgeDays As %Integer, namespaces As %String, analyzers As %String, Output scanId As %String, verbose As %Boolean = 0) As %Status
{
    If ..IsRunning() {
        Quit $$$ERROR($$$GeneralError, "An orphan scan is already running")
    }
    Set sc = ..Create(minAgeDays, namespaces, analyzers, .scanId)
    Quit:$$$ISERR(sc) sc
    Quit ..Execute(scanId, verbose)
}

/// True while a scan holds the scan lock
ClassMethod IsRunning() As %Boolean
{
    Lock +^isc.bytehunter.OrphanScan:0
    Quit:'$test 1
    Lock -^isc.bytehunter.OrphanScan
    Quit 0
}

/// Scans still marked running or queued while nobody holds the lock ended without recording an error
ClassMethod MarkDeadScans()
{
    Lock +^isc.bytehunter.OrphanScan:0
    Quit:'$test
    Set message = "Scan process ended unexpectedly, no error was recorded"
    &sql(UPDATE isc_bytehunter_data.OrphanScan SET Status = 'failed', Message = :message, EndTime = {fn NOW()} WHERE Status = 'running')
    Set now = $horolog, seconds = $piece(now, ",", 2) - 300, days = +now
    If seconds<0 {
        Set days = days - 1, seconds = seconds + 86400
    }
    Set cutoff = $zdatetime(days_","_seconds, 3)
    &sql(UPDATE isc_bytehunter_data.OrphanScan SET Status = 'failed', Message = 'Scan did not start', EndTime = {fn NOW()} WHERE Status = 'queued' AND StartTime < :cutoff)
    Lock -^isc.bytehunter.OrphanScan
}

/// Ask a running scan to stop at its next check
ClassMethod Cancel(scanId As %String) As %Status
{
    Set scan = ##class(isc.bytehunter.data.OrphanScan).%OpenId(scanId, , .sc)
    Quit:$$$ISERR(sc) sc
    Quit:(scan.Status'="running")&&(scan.Status'="queued") $$$ERROR($$$GeneralError, "Orphan scan "_scanId_" is not running")
    Set scan.CancelRequested = 1
    Quit scan.%Save()
}

/// The class of an analyzer, "" for an unknown name
ClassMethod AnalyzerClass(name As %String) As %String
{
    Quit:name="" ""
    Quit $piece($piece(","_..#ANALYZERS, ","_name_":", 2), ",")
}

/// Names of all analyzers, comma separated
ClassMethod AnalyzerNames() As %String
{
    Set names = "", list = ..#ANALYZERS
    For i = 1:1:$length(list, ",") {
        Set names = names _ $select(names="": "", 1: ",") _ $piece($piece(list, ",", i), ":")
    }
    Quit names
}

ClassMethod Create(minAgeDays As %Integer, namespaces As %String, analyzers As %String, Output scanId As %String) As %Status [ Private ]
{
    Set:minAgeDays="" minAgeDays = ##class(isc.bytehunter.Config).Get("OrphanMinAgeDays")
    Set sc = ##class(isc.bytehunter.Config).CheckMinAge(minAgeDays)
    Quit:$$$ISERR(sc) sc
    // names as typed in the Task Manager: "interop, DSTime" is fine
    Set known = ..AnalyzerNames(), analyzers = $zconvert($translate(analyzers, " "), "L")
    Set:analyzers="" analyzers = known
    For i = 1:1:$length(analyzers, ",") {
        Set name = $piece(analyzers, ",", i)
        Return:(","_known_",")'[(","_name_",") $$$ERROR($$$GeneralError, "Unknown analyzer: "_name_" (known: "_known_")")
    }
    Set namespaces = $zconvert($translate(namespaces, " "), "U")
    Set sc = ##class(isc.bytehunter.collect.Namespaces).List(.all)
    Quit:$$$ISERR(sc) sc
    For i = 1:1:$length(namespaces, ",") {
        Set ns = $piece(namespaces, ",", i)
        If (ns'="") && '$data(all(ns)) {
            Return $$$ERROR($$$GeneralError, "Unknown namespace: "_ns)
        }
    }
    Set scan = ##class(isc.bytehunter.data.OrphanScan).%New()
    Set scan.MinAgeDays = +minAgeDays
    Set scan.Namespaces = namespaces
    Set scan.Analyzers = analyzers
    Set sc = scan.%Save()
    Set scanId = scan.%Id()
    Quit sc
}

ClassMethod Fail(scanId As %String, message As %String) [ Private ]
{
    Set scan = ##class(isc.bytehunter.data.OrphanScan).%OpenId(scanId)
    Quit:'$isobject(scan)
    Set scan.Status = "failed", scan.Message = message, scan.EndTime = $zdatetime($horolog, 3)
    Do scan.%Save()
}

/// Scan into an existing (queued) scan
ClassMethod Execute(scanId As %String, verbose As %Boolean = 0) As %Status
{
    Lock +^isc.bytehunter.OrphanScan:..#LOCKWAIT
    If '$test {
        Do ..Fail(scanId, "An orphan scan is already running")
        Quit $$$ERROR($$$GeneralError, "An orphan scan is already running")
    }
    Do ..MarkDeadScans()
    Set scanner = ..%New()
    Set scanner.Verbose = verbose
    Set sc = scanner.Go(scanId)
    Lock -^isc.bytehunter.OrphanScan
    Quit sc
}

Method Go(scanId As %String) As %Status [ Private ]
{
    Set sc = $$$OK
    Try {
        Set ..Scan = ##class(isc.bytehunter.data.OrphanScan).%OpenId(scanId, , .sc)
        $$$ThrowOnError(sc)
        Kill @##class(isc.bytehunter.data.OrphanScan).#CANDIDATES@(scanId), ^||bh.r
        Set ..References = ##class(isc.bytehunter.orphans.References).%New()
        Set ..Scan.Status = "running"
        Set ..Scan.StartTime = $zdatetime($horolog, 3)
        Set now = $horolog, ..Scan.Cutoff = $zdatetime(($piece(now, ",") - ..Scan.MinAgeDays) _ "," _ $piece(now, ",", 2), 3)
        Set ..Scan.JobId = $job
        Set ..Scan.Snapshot = ##class(isc.bytehunter.data.Snapshot).LatestId()
        Do ..Progress(1, "Starting")

        Set analyzers = ..Scan.Analyzers, count = $length(analyzers, ",")
        For i = 1:1:count {
            Set name = $piece(analyzers, ",", i)
            Set class = ..AnalyzerClass(name)
            Set analyzer = $classmethod(class, "%New", $this, (i - 1) / count * 98 + 1, i / count * 98 + 1)
            Set started = $zhorolog
            $$$ThrowOnError(analyzer.Run())
            Write:..Verbose "     ", name, " took ", $fnumber($zhorolog - started, "", 1), " s", !
        }
        Set ..Scan.Status = "completed"
        Set ..Scan.EndTime = $zdatetime($horolog, 3)
        Do ..Progress(100, "Completed")
    } Catch ex {
        Set sc = ex.AsStatus()
        If $isobject(..Scan) {
            Set cancelled = ##class(isc.bytehunter.data.OrphanScan).CancelRequestedGetStored(scanId)
            Set ..Scan.Status = $select(cancelled: "cancelled", 1: "failed")
            Set ..Scan.Message = $select(cancelled: "Cancelled", 1: $system.Status.GetErrorText(sc))
            Set ..Scan.EndTime = $zdatetime($horolog, 3)
            Do ..Scan.%Save()
            Set:cancelled sc = $$$OK
        }
    }
    Kill ^||bh.r
    Quit sc
}

/// Record progress; throws when the scan was cancelled
Method Progress(percent As %Numeric, text As %String)
{
    If ##class(isc.bytehunter.data.OrphanScan).CancelRequestedGetStored(..Scan.%Id()) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Cancelled"))
    }
    Set ..Scan.Progress = percent \ 1
    Set ..Scan.ProgressText = text
    $$$ThrowOnError(..Scan.%Save())
    Write:..Verbose $justify(..Scan.Progress, 3), "% ", text, !
}

}
