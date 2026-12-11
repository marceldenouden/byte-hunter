/// JSON API used by the byte-hunter web UI. Requires %Admin_Manage:USE.
/// The size views take filters: includeSystem=1 adds system databases, hideInterop=1 and
/// hideHealthShare=1 leave out the Interoperability and HealthShare categories.
Class isc.bytehunter.api.REST Extends %CSP.REST
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

Parameter HandleCorsRequest = 0;

/// Log in once with Basic authentication, then the session cookie authenticates later requests
Parameter UseSession As BOOLEAN = 1;

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/snapshots" Method="GET" Call="ListSnapshots"/>
<Route Url="/snapshots" Method="POST" Call="StartScan"/>
<Route Url="/snapshots/latest" Method="GET" Call="GetLatest"/>
<Route Url="/snapshots/sizes" Method="GET" Call="GetSnapshotSizes"/>
<Route Url="/snapshots/:id" Method="GET" Call="GetSnapshot"/>
<Route Url="/snapshots/:id" Method="DELETE" Call="DeleteSnapshot"/>
<Route Url="/snapshots/:id/databases" Method="GET" Call="GetDatabases"/>
<Route Url="/snapshots/:id/namespaces" Method="GET" Call="GetNamespaces"/>
<Route Url="/snapshots/:id/namespaces/:ns" Method="GET" Call="GetNamespace"/>
<Route Url="/snapshots/:id/namespaces/:ns/tree" Method="GET" Call="GetTree"/>
<Route Url="/compare" Method="GET" Call="Compare"/>
<Route Url="/snapshots/:id/namespaces/:ns/classes" Method="GET" Call="GetClassGrowth"/>
<Route Url="/namespaces/:ns/classes/history" Method="GET" Call="GetClassHistory"/>
<Route Url="/namespaces/:ns/dstime" Method="GET" Call="GetDSTime"/>
<Route Url="/namespaces/:ns/streams" Method="GET" Call="GetStreams"/>
<Route Url="/orphans/scans" Method="GET" Call="ListOrphanScans"/>
<Route Url="/orphans/scans" Method="POST" Call="StartOrphanScan"/>
<Route Url="/orphans/scans/:id" Method="GET" Call="GetOrphanScan"/>
<Route Url="/orphans/scans/:id" Method="DELETE" Call="DeleteOrphanScan"/>
<Route Url="/orphans/scans/:id/cancel" Method="POST" Call="CancelOrphanScan"/>
<Route Url="/orphans/scans/:id/findings" Method="GET" Call="GetOrphanFindings"/>
<Route Url="/orphans/findings/:id/candidates" Method="GET" Call="GetCandidates"/>
<Route Url="/orphans/findings/:id/delete" Method="POST" Call="DeleteOrphans"/>
<Route Url="/orphans/deletions/:id" Method="GET" Call="GetDeletion"/>
<Route Url="/orphans/deletions/:id/cancel" Method="POST" Call="CancelDeletion"/>
<Route Url="/orphans/deletions/:id/exports" Method="DELETE" Call="DeleteExports"/>
<Route Url="/cleanup" Method="POST" Call="SwitchCleanup"/>
<Route Url="/cleanup/exports" Method="GET" Call="GetExportInfo"/>
<Route Url="/cleanup/exports" Method="POST" Call="SetExportFolder"/>
<Route Url="/status" Method="GET" Call="GetStatus"/>
<Route Url="/logout" Method="POST" Call="Logout"/>
</Routes>
}

ClassMethod OnPreDispatch(pUrl As %String, pMethod As %String, ByRef pContinue As %Boolean) As %Status
{
    // the namespace detail with all globals can be MBs of JSON; gzip when the browser accepts it
    Set %response.GzipOutput = 1
    If '$system.Security.Check("%Admin_Manage", "USE") {
        Set pContinue = 0
        Do ..ReportHttpStatusCode(..#HTTP403FORBIDDEN, $$$ERROR($$$GeneralError, "byte-hunter requires the %Admin_Manage:USE privilege"))
    }
    Quit $$$OK
}

ClassMethod ListSnapshots() As %Status
{
    Quit ..Reply(##class(isc.bytehunter.Query).Snapshots())
}

/// Body (optional): {"mode": "fast" | "exact"}
ClassMethod StartScan() As %Status
{
    Set mode = ""
    If $isobject(%request.Content) && (%request.Content.Size > 0) {
        Set mode = ##class(%DynamicObject).%FromJSON(%request.Content).mode
    }
    If (mode '= "") && (mode '= "fast") && (mode '= "exact") {
        Quit ..ErrorReply(..#HTTP400BADREQUEST, "mode must be fast or exact")
    }
    Set sc = ##class(isc.bytehunter.Collector).Start(mode, .id)
    If $$$ISERR(sc) {
        Quit ..ErrorReply(..#HTTP409CONFLICT, $system.Status.GetErrorText(sc))
    }
    Set %response.Status = ..#HTTP202ACCEPTED
    Quit ..Reply(##class(isc.bytehunter.Query).Snapshot(id))
}

ClassMethod GetLatest() As %Status
{
    Set id = ##class(isc.bytehunter.data.Snapshot).LatestId()
    Quit:id="" ..ErrorReply(..#HTTP404NOTFOUND, "No completed snapshot yet")
    Quit ..Reply(##class(isc.bytehunter.Query).Snapshot(id))
}

/// Space byte-hunter's tables take, with an estimate per snapshot
ClassMethod GetSnapshotSizes() As %Status
{
    Quit ..Reply(##class(isc.bytehunter.Query).SnapshotSizes())
}

ClassMethod GetSnapshot(id As %String) As %Status
{
    Quit:'..Exists(id) ..NotFound(id)
    Quit ..Reply(##class(isc.bytehunter.Query).Snapshot(id))
}

ClassMethod DeleteSnapshot(id As %String) As %Status
{
    Quit:'..Exists(id) ..NotFound(id)
    Set snapshot = ##class(isc.bytehunter.data.Snapshot).%OpenId(id)
    If snapshot.Status = "running" {
        Quit ..ErrorReply(..#HTTP409CONFLICT, "Snapshot is still running")
    }
    Set sc = ##class(isc.bytehunter.data.Snapshot).%DeleteId(id)
    Quit:$$$ISERR(sc) sc
    Quit ..Reply({"deleted": (id)})
}

ClassMethod GetDatabases(id As %String) As %Status
{
    Quit:'..Exists(id) ..NotFound(id)
    Quit ..Reply(##class(isc.bytehunter.Query).Databases(id))
}

ClassMethod GetNamespaces(id As %String) As %Status
{
    Quit:'..Exists(id) ..NotFound(id)
    Quit ..Reply(##class(isc.bytehunter.Query).Namespaces(id, ..IncludeSystem(), ..Hide()))
}

ClassMethod GetNamespace(id As %String, ns As %String) As %Status
{
    Quit:'..Exists(id) ..NotFound(id)
    Set top = $get(%request.Data("top", 1), ##class(isc.bytehunter.Query).#TOPGLOBALS)
    Quit ..Reply(##class(isc.bytehunter.Query).Namespace(id, ns, ..IncludeSystem(), top, ..Hide()))
}

ClassMethod GetTree(id As %String, ns As %String) As %Status
{
    Quit:'..Exists(id) ..NotFound(id)
    Quit ..Reply(##class(isc.bytehunter.Query).Tree(id, ns, ..IncludeSystem(), ..Hide()))
}

/// ?from=id&to=id
ClassMethod Compare() As %Status
{
    Set from = $get(%request.Data("from", 1)), to = $get(%request.Data("to", 1))
    Quit:'..Exists(from) ..NotFound(from)
    Quit:'..Exists(to) ..NotFound(to)
    If '..IsBefore(from, to) {
        Quit ..ErrorReply(..#HTTP400BADREQUEST, "from must be an older snapshot than to")
    }
    Set top = $get(%request.Data("top", 1), ##class(isc.bytehunter.Query).#TOPGLOBALS)
    Quit ..Reply(##class(isc.bytehunter.Query).Compare(from, to, top, ..Hide()))
}

/// Class growth up to snapshot :id. ?days=30 (0 = all snapshots) or ?from=id, &top=
ClassMethod GetClassGrowth(id As %String, ns As %String) As %Status
{
    Quit:'..Exists(id) ..NotFound(id)
    Set from = $get(%request.Data("from", 1))
    Quit:(from'="")&&'..Exists(from) ..NotFound(from)
    If (from '= "") && '..IsBefore(from, id) {
        Quit ..ErrorReply(..#HTTP400BADREQUEST, "from must be an older snapshot than :id")
    }
    Set days = $get(%request.Data("days", 1), 30)
    Set top = $get(%request.Data("top", 1), ##class(isc.bytehunter.Query).#TOPGLOBALS)
    Quit ..Reply(##class(isc.bytehunter.Query).ClassGrowth(id, ns, from, days, ..IncludeSystem(), top, ..Hide()))
}

/// ?class=Package.Class
ClassMethod GetClassHistory(ns As %String) As %Status
{
    Set class = $get(%request.Data("class", 1))
    Quit:class="" ..ErrorReply(..#HTTP400BADREQUEST, "class is required")
    Quit ..Reply(##class(isc.bytehunter.Query).ClassHistory(ns, class))
}

/// Pending IRIS BI changes in ^OBJ.DSTIME, counted live (not from a snapshot)
ClassMethod GetDSTime(ns As %String) As %Status
{
    Quit ..Reply(##class(isc.bytehunter.DSTime).Pending(ns))
}

/// The streams in ^CacheStream, counted live (not from a snapshot)
ClassMethod GetStreams(ns As %String) As %Status
{
    Quit ..Reply(##class(isc.bytehunter.Streams).Shared(ns))
}

ClassMethod ListOrphanScans() As %Status
{
    Quit ..Reply(##class(isc.bytehunter.API).ListOrphanScans())
}

/// Body (optional): {"minAgeDays": 31, "namespaces": [...], "analyzers": [...]}. Runs in the background.
ClassMethod StartOrphanScan() As %Status
{
    Set options = {}
    If $isobject(%request.Content) && (%request.Content.Size > 0) {
        Try {
            Set options = ##class(%DynamicObject).%FromJSON(%request.Content)
        } Catch {
            Return ..ErrorReply(..#HTTP400BADREQUEST, "Body must be a JSON object")
        }
    }
    If ##class(isc.bytehunter.API).IsRunning("orphans") {
        Quit ..ErrorReply(..#HTTP409CONFLICT, "An orphan scan is already running")
    }
    Set options.wait = 0
    Set sc = ##class(isc.bytehunter.API).OrphanScan(.id, options)
    Quit:$$$ISERR(sc) ..ErrorReply(..#HTTP400BADREQUEST, $system.Status.GetErrorText(sc))
    Set %response.Status = ..#HTTP202ACCEPTED
    Quit ..Reply(##class(isc.bytehunter.API).GetOrphanScan(id))
}

/// ?namespace= limits the findings to one namespace
ClassMethod GetOrphanScan(id As %String) As %Status
{
    Set scan = ##class(isc.bytehunter.API).GetOrphanScan(id, $get(%request.Data("namespace", 1)))
    Quit:scan="" ..ErrorReply(..#HTTP404NOTFOUND, "Orphan scan "_id_" not found")
    Quit ..Reply(scan)
}

ClassMethod DeleteOrphanScan(id As %String) As %Status
{
    Quit:'##class(isc.bytehunter.data.OrphanScan).%ExistsId(id) ..ErrorReply(..#HTTP404NOTFOUND, "Orphan scan "_id_" not found")
    Set sc = ##class(isc.bytehunter.API).DeleteOrphanScan(id)
    Quit:$$$ISERR(sc) ..ErrorReply(..#HTTP409CONFLICT, $system.Status.GetErrorText(sc))
    Quit ..Reply({"deleted": (id)})
}

ClassMethod CancelOrphanScan(id As %String) As %Status
{
    Quit:'##class(isc.bytehunter.data.OrphanScan).%ExistsId(id) ..ErrorReply(..#HTTP404NOTFOUND, "Orphan scan "_id_" not found")
    Set sc = ##class(isc.bytehunter.API).CancelOrphanScan(id)
    Quit:$$$ISERR(sc) ..ErrorReply(..#HTTP409CONFLICT, $system.Status.GetErrorText(sc))
    Quit ..Reply(##class(isc.bytehunter.API).GetOrphanScan(id))
}

/// ?namespace= limits the findings to one namespace
ClassMethod GetOrphanFindings(id As %String) As %Status
{
    Quit:'##class(isc.bytehunter.data.OrphanScan).%ExistsId(id) ..ErrorReply(..#HTTP404NOTFOUND, "Orphan scan "_id_" not found")
    Quit ..Reply(##class(isc.bytehunter.API).GetOrphanFindings(id, $get(%request.Data("namespace", 1))))
}

/// The candidates of a finding: JSON with ?max= (default 1000, 0 = all), or all as CSV with ?format=csv
ClassMethod GetCandidates(id As %String) As %Status
{
    Quit:'##class(isc.bytehunter.data.OrphanFinding).%ExistsId(id) ..ErrorReply(..#HTTP404NOTFOUND, "Finding "_id_" not found")
    If $get(%request.Data("format", 1)) = "csv" {
        Set finding = ##class(isc.bytehunter.data.OrphanFinding).%OpenId(id)
        Set %response.ContentType = "text/csv"
        Do %response.SetHeader("Content-Disposition", "attachment; filename=""orphans-"_finding.Scan.%Id()_"-"_id_".csv""")
        // the candidates are object IDs, whole globals (deleted-classes), stream IDs in a stream global
        // (global-streams) or files in a folder, or the paths of missing files (file-streams)
        Write "namespace,database,", $case(finding.Analyzer, "deleted-classes": "class,global", "global-streams": "location,stream", "file-streams": "target,file", "dstime": "class,node", : "class,id"), $char(13, 10)
        Set candidates = ##class(isc.bytehunter.data.OrphanScan).#CANDIDATES, scan = finding.Scan.%Id(), key = ""
        For {
            Set key = $order(@candidates@(scan, id, key))
            Quit:key=""
            Write finding.Namespace, ",", finding.Database, ",", finding.Target, ",", key, $char(13, 10)
        }
        Quit $$$OK
    }
    Quit ..Reply(##class(isc.bytehunter.API).GetCandidates(id, $get(%request.Data("max", 1), 1000)))
}

/// Body: {"confirm": "yes"} to delete, or {"checkOnly": true} to check; "export": false skips the export.
/// Runs in the background; 403 without the right to delete.
ClassMethod DeleteOrphans(id As %String) As %Status
{
    Quit:'##class(isc.bytehunter.data.OrphanFinding).%ExistsId(id) ..ErrorReply(..#HTTP404NOTFOUND, "Finding "_id_" not found")
    Quit:'##class(isc.bytehunter.API).CanDelete() ..ErrorReply(..#HTTP403FORBIDDEN, "Deleting orphans is switched off, or needs the ByteHunter_Cleanup:USE privilege")
    Set options = {}
    If $isobject(%request.Content) && (%request.Content.Size > 0) {
        Try {
            Set options = ##class(%DynamicObject).%FromJSON(%request.Content)
        } Catch {
            Return ..ErrorReply(..#HTTP400BADREQUEST, "Body must be a JSON object")
        }
    }
    Set options.wait = 0
    Set sc = ##class(isc.bytehunter.API).DeleteOrphans(.deletionId, id, options)
    Quit:$$$ISERR(sc) ..ErrorReply(..#HTTP409CONFLICT, $system.Status.GetErrorText(sc))
    Set %response.Status = ..#HTTP202ACCEPTED
    Quit ..Reply(##class(isc.bytehunter.API).GetDeletion(deletionId))
}

/// Body: {"enabled": true, "confirm": "yes"} switches Byte Killer on, {"enabled": false} off. 403 without the right.
ClassMethod SwitchCleanup() As %Status
{
    Quit:'##class(isc.bytehunter.orphans.Cleaner).HasRight() ..ErrorReply(..#HTTP403FORBIDDEN, "Switching Byte Killer on or off needs the ByteHunter_Cleanup:USE privilege")
    Set options = {}
    If $isobject(%request.Content) && (%request.Content.Size > 0) {
        Try {
            Set options = ##class(%DynamicObject).%FromJSON(%request.Content)
        } Catch {
            Return ..ErrorReply(..#HTTP400BADREQUEST, "Body must be a JSON object")
        }
    }
    Set sc = ##class(isc.bytehunter.API).SwitchCleanup(''options.enabled, options)
    Quit:$$$ISERR(sc) ..ErrorReply(..#HTTP400BADREQUEST, $system.Status.GetErrorText(sc))
    Set result = {}
    Do result.%Set("cleanupEnabled", ##class(isc.bytehunter.orphans.Cleaner).Enabled(), "boolean")
    Quit ..Reply(result)
}

ClassMethod GetDeletion(id As %String) As %Status
{
    Set deletion = ##class(isc.bytehunter.API).GetDeletion(id)
    Quit:deletion="" ..ErrorReply(..#HTTP404NOTFOUND, "Deletion "_id_" not found")
    Quit ..Reply(deletion)
}

/// Delete the exports of a deletion. 403 without the right.
ClassMethod DeleteExports(id As %String) As %Status
{
    Quit:'##class(isc.bytehunter.data.Deletion).%ExistsId(id) ..ErrorReply(..#HTTP404NOTFOUND, "Deletion "_id_" not found")
    Quit:'##class(isc.bytehunter.orphans.Cleaner).HasRight() ..ErrorReply(..#HTTP403FORBIDDEN, "Deleting exports needs the ByteHunter_Cleanup:USE privilege")
    Set sc = ##class(isc.bytehunter.API).DeleteExports(id)
    Quit:$$$ISERR(sc) ..ErrorReply(..#HTTP409CONFLICT, $system.Status.GetErrorText(sc))
    Quit ..Reply(##class(isc.bytehunter.API).GetDeletion(id))
}

ClassMethod GetExportInfo() As %Status
{
    Quit ..Reply(##class(isc.bytehunter.API).ExportInfo())
}

/// Body: {"folder": "D:\\exports\\"}, "" for the default. 403 without the right.
ClassMethod SetExportFolder() As %Status
{
    Quit:'##class(isc.bytehunter.orphans.Cleaner).HasRight() ..ErrorReply(..#HTTP403FORBIDDEN, "Setting the export folder needs the ByteHunter_Cleanup:USE privilege")
    Try {
        Set body = ##class(%DynamicObject).%FromJSON(%request.Content)
    } Catch {
        Return ..ErrorReply(..#HTTP400BADREQUEST, "Body must be a JSON object")
    }
    Set sc = ##class(isc.bytehunter.API).SetExportFolder(body.folder)
    Quit:$$$ISERR(sc) ..ErrorReply(..#HTTP400BADREQUEST, $system.Status.GetErrorText(sc))
    Quit ..Reply(##class(isc.bytehunter.API).ExportInfo())
}

ClassMethod CancelDeletion(id As %String) As %Status
{
    Quit:'##class(isc.bytehunter.data.Deletion).%ExistsId(id) ..ErrorReply(..#HTTP404NOTFOUND, "Deletion "_id_" not found")
    Set sc = ##class(isc.bytehunter.API).CancelDeletion(id)
    Quit:$$$ISERR(sc) ..ErrorReply(..#HTTP409CONFLICT, $system.Status.GetErrorText(sc))
    Quit ..Reply(##class(isc.bytehunter.API).GetDeletion(id))
}

/// Whether a scan is running, the user and namespace the API runs as, and whether this is
/// IRIS for Health or HealthShare (healthcare: the dashboard shows the HealthShare filter only there)
ClassMethod GetStatus() As %Status
{
    Set status = {"running": (##class(isc.bytehunter.Collector).IsRunning()), "user": ($username), "namespace": ($namespace), "version": (##class(isc.bytehunter.API).Version())}
    Do status.%Set("healthcare", ##class(isc.bytehunter.API).IsHealthcare(), "boolean")
    // Byte Killer: deleting switched on, and whether this user may delete
    Do status.%Set("cleanupEnabled", ##class(isc.bytehunter.orphans.Cleaner).Enabled(), "boolean")
    Do status.%Set("canDelete", ##class(isc.bytehunter.API).CanDelete(), "boolean")
    // may switch Byte Killer on or off
    Do status.%Set("cleanupRight", ##class(isc.bytehunter.orphans.Cleaner).HasRight(), "boolean")
    Quit ..Reply(status)
}

ClassMethod Logout() As %Status
{
    Set %session.EndSession = 1
    Quit ..Reply({"loggedOut": true})
}

/// Snapshot <var>from</var> started before <var>to</var> (same second: lower ID)
ClassMethod IsBefore(from As %String, to As %String) As %Boolean [ Private ]
{
    Set fromTime = ##class(isc.bytehunter.data.Snapshot).StartTimeGetStored(from)
    Set toTime = ##class(isc.bytehunter.data.Snapshot).StartTimeGetStored(to)
    Quit (fromTime ']] toTime) && ((fromTime '= toTime) || (from < to))
}

ClassMethod IncludeSystem() As %Boolean [ Private ]
{
    Quit ''$get(%request.Data("includeSystem", 1))
}

/// Categories to leave out: ?hideInterop=1&hideHealthShare=1
ClassMethod Hide() As %List [ Private ]
{
    Set hide = ""
    Set:''$get(%request.Data("hideInterop", 1)) hide = hide _ $listbuild(##class(isc.bytehunter.Categorizer).#INTEROPERABILITY)
    If ''$get(%request.Data("hideHealthShare", 1)) {
        Set hide = hide _ $listbuild(##class(isc.bytehunter.Categorizer).#HEALTHSHARE)
    }
    Quit hide
}

ClassMethod Exists(id As %String) As %Boolean [ Private ]
{
    Quit (id '= "") && ##class(isc.bytehunter.data.Snapshot).%ExistsId(id)
}

ClassMethod NotFound(id As %String) As %Status [ Private ]
{
    Quit ..ErrorReply(..#HTTP404NOTFOUND, "Snapshot "_id_" not found")
}

ClassMethod ErrorReply(httpStatus As %String, message As %String) As %Status [ Private ]
{
    Set %response.Status = httpStatus
    Quit ..Reply({"error": (message)})
}

ClassMethod Reply(data As %DynamicAbstractObject) As %Status [ Private ]
{
    Do data.%ToJSON()
    Quit $$$OK
}

}
