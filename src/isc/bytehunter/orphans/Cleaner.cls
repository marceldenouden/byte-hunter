/// Deletes the orphans of one finding ("Byte Killer"). Off unless the CleanupEnabled setting is 1, and only
/// for users with USE on the ByteHunter_Cleanup resource. Only the proven orphans (the finding's candidates)
/// of high and medium confidence findings of the kinds an analyzer lists in its DELETABLE parameter.
/// Each candidate is checked again with the scan's own test just before it goes; one that no longer passes
/// is skipped. By default each is exported first. Every deletion is recorded in data.Deletion, and written
/// to the IRIS audit log as the ByteHunter/Cleanup/Delete event. Use isc.bytehunter.API to start one.
Class isc.bytehunter.orphans.Cleaner Extends %RegisteredObject
{

/// The resource that allows deleting, created by the installer
Parameter RESOURCE = "ByteHunter_Cleanup";

/// Confidence levels whose findings can be deleted
Parameter CONFIDENCES = ",high,medium,";

/// The IRIS audit event: source, type, name
Parameter AUDITEVENT = "ByteHunter,Cleanup,Delete";

/// The IRIS audit event for switching deleting on or off
Parameter SWITCHEVENT = "ByteHunter,Cleanup,Switch";

/// Seconds a deletion waits for the lock
Parameter LOCKWAIT = 10;

/// Candidates between progress updates (and cancel checks)
Parameter BATCH = 100;

Property Deletion As isc.bytehunter.data.Deletion;

Property Verbose As %Boolean [ InitialExpression = 0 ];

/// The last 5% step written to the terminal
Property Shown As %Integer [ InitialExpression = -1, Private ];

/// Deleting is switched on (CleanupEnabled)
ClassMethod Enabled() As %Boolean
{
    Quit ''##class(isc.bytehunter.Config).Get("CleanupEnabled")
}

/// Deleting is switched on and the current user has the right to delete
ClassMethod CanDelete() As %Boolean
{
    Quit ..Enabled() && ..HasRight()
}

/// The current user has the right to delete, whether or not deleting is switched on
ClassMethod HasRight() As %Boolean
{
    Quit $system.Security.Check(..#RESOURCE, "USE")
}

/// Switch deleting on or off for the whole instance (the CleanupEnabled setting): needs the right to
/// delete, and the confirmation "yes" to switch on. Written to the IRIS audit log.
ClassMethod Switch(on As %Boolean, confirm As %String = "") As %Status
{
    Quit:'..HasRight() $$$ERROR($$$GeneralError, "Switching Byte Killer on or off requires the "_..#RESOURCE_":USE privilege")
    Quit:on&&(confirm'="yes") $$$ERROR($$$GeneralError, "Switching Byte Killer on needs the confirmation ""yes""")
    Set sc = ##class(isc.bytehunter.Config).Set("CleanupEnabled", ''on)
    Quit:$$$ISERR(sc) sc
    Set event = ..#SWITCHEVENT
    Do $system.Security.Audit($piece(event, ","), $piece(event, ",", 2), $piece(event, ",", 3), {"enabled": (''on)}.%ToJSON(),
        "byte-hunter: deleting orphans switched "_$select(on: "on (Byte Killer)", 1: "off"))
    Quit $$$OK
}

/// The finding's orphans can be deleted (whoever asks): returns why not, "" when they can
ClassMethod NotDeletable(finding As isc.bytehunter.data.OrphanFinding) As %String
{
    Set class = ##class(isc.bytehunter.orphans.Scanner).AnalyzerClass(finding.Analyzer)
    Quit:class="" "Unknown analyzer "_finding.Analyzer
    Quit:..#CONFIDENCES'[(","_finding.Confidence_",") "Only findings of high or medium confidence can be deleted"
    // the analyzer's own reason first: it can say why better than the kind can
    Set why = $classmethod(class, "Refuse", finding)
    Quit:why'="" why
    If (","_$parameter(class, "DELETABLE")_",")'[(","_finding.Kind_",") {
        Quit "Findings of kind "_finding.Kind_" cannot be deleted (yet)"
    }
    Quit:'finding.Orphans "The finding has no orphans proven old enough"
    Quit:finding.Scan.Status'="completed" "The orphan scan did not complete"
    Set last = ##class(isc.bytehunter.data.Deletion).LatestOf(finding.%Id())
    If (last'="") && (##class(isc.bytehunter.data.Deletion).StatusGetStored(last)="completed") {
        Quit "The orphans of this finding were deleted already"
    }
    Quit ""
}

/// What deletions other than the finding's own removed of its orphans, "" when none did:
/// {"how", "deletions", "deleted", "bytes"}. Only real deletions (no checks, not restored) started after the
/// finding's scan count.
/// <ul>
/// <li>how "deletion": deletions of the same namespace, kind and target, started from another scan's finding;
/// their recorded keys tell which orphans they deleted.</li>
/// <li>how "bodies": for the streams and files only orphaned bodies hold (orphan-body-stream, orphan-body-file),
/// deletions of message bodies in the same namespace; the streams and files that no longer exist went with
/// them.</li>
/// </ul>
ClassMethod DeletedElsewhere(finding As isc.bytehunter.data.OrphanFinding) As %DynamicObject
{
    Set scan = finding.Scan.%Id(), since = finding.Scan.StartTime, findingId = finding.%Id()
    Set candidates = ##class(isc.bytehunter.data.OrphanScan).#CANDIDATES, keys = ##class(isc.bytehunter.data.Deletion).#KEYS
    Set real = " AND CheckOnly = 0 AND Deleted > 0 AND Status IN ('completed', 'cancelled', 'failed') AND StartTime >= ?"
    Set (deletions, deleted, bytes) = 0, ids = []
    If (finding.Kind = "orphan-body-stream") || (finding.Kind = "orphan-body-file") {
        Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID FROM isc_bytehunter_data.Deletion WHERE Namespace = ? AND Kind = 'body-without-header'"_real, finding.Namespace, since)
        While rs.%Next() {
            Do ids.%Push(+rs.ID)
        }
        Quit:'ids.%Size() ""
        // gone since: streams in the finding's global, files in its folder
        Set file = (finding.Kind = "orphan-body-file")
        Set where = $select(file: ##class(%File).NormalizeDirectory(finding.Target), 1: "^|""" _ finding.Namespace _ """|" _ $extract(finding.Target, 2, *))
        Set key = ""
        For {
            Set key = $order(@candidates@(scan, findingId, key), 1, size)
            Quit:key=""
            Set gone = $select(file: '##class(%File).Exists(##class(%File).NormalizeFilename(key, where)), 1: '$data(@where@(key)))
            If gone {
                Set deleted = deleted + 1, bytes = bytes + size
            }
        }
        Quit:'deleted ""
        Quit {"how": "bodies", "deletions": (ids), "deleted": (deleted), "bytes": (bytes)}
    }
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID FROM isc_bytehunter_data.Deletion WHERE Namespace = ? AND Kind = ? AND Target = ? AND Finding <> ?"_real,
        finding.Namespace, finding.Kind, finding.Target, findingId, since)
    While rs.%Next() {
        Set id = rs.ID, key = "", counted = 0
        For {
            Set key = $order(@keys@(id, key), 1, info)
            Quit:key=""
            Continue:$list(info, 1)'="deleted"
            If $data(done(key)) || '$data(@candidates@(scan, findingId, key), size) {
                Continue
            }
            Set done(key) = "", deleted = deleted + 1, bytes = bytes + size, counted = 1
        }
        Do:counted ids.%Push(+id)
    }
    Quit:'deleted ""
    Quit {"how": "deletion", "deletions": (ids), "deleted": (deleted), "bytes": (bytes)}
}

/// Start a deletion in a background job and return its id straight away
ClassMethod Start(findingId As %String, checkOnly As %Boolean, export As %Boolean, Output deletionId As %String) As %Status
{
    Set sc = ..Create(findingId, checkOnly, export, .deletionId)
    Quit:$$$ISERR(sc) sc
    Job ..Execute(deletionId)::5
    If '$test {
        Do ..Fail(deletionId, "Could not start background job")
        Quit $$$ERROR($$$GeneralError, "Could not start background job")
    }
    Quit $$$OK
}

/// Delete in the current process
ClassMethod Run(findingId As %String, checkOnly As %Boolean, export As %Boolean, Output deletionId As %String, verbose As %Boolean = 0) As %Status
{
    Set sc = ..Create(findingId, checkOnly, export, .deletionId)
    Quit:$$$ISERR(sc) sc
    Quit ..Execute(deletionId, verbose)
}

/// True while a deletion holds the lock
ClassMethod IsRunning() As %Boolean
{
    Lock +^isc.bytehunter.Deletion:0
    Quit:'$test 1
    Lock -^isc.bytehunter.Deletion
    Quit 0
}

/// Mark the deletions whose process ended without finishing them (IRIS restarted, the process was stopped)
/// failed: still "running", or "queued" for more than a minute, while no deletion runs or their own process is
/// gone. Otherwise they would stay "running" for good, and could not be restored. Returns how many.
/// <p>A deletion holds the lock from before it is "running" until after its last save. So the record is read
/// first and the lock checked after: a deletion that took the lock in between is seen running, not stale.
ClassMethod Reconcile() As %Integer
{
    // a minute ago
    Set now = $horolog, day = +now, seconds = $piece(now, ",", 2) - 60
    If seconds < 0 {
        Set day = day - 1, seconds = seconds + 86400
    }
    Set count = 0, queued = $zdatetime(day _ "," _ seconds, 3)
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID FROM isc_bytehunter_data.Deletion WHERE Status IN ('running', 'queued')")
    While rs.%Next() {
        Set:..Stale(rs.ID, queued) count = count + 1
    }
    Quit count
}

/// Mark one deletion failed when it is stale, see Reconcile; <var>queued</var>: before this a queued deletion
/// should have started
ClassMethod Stale(deletionId As %String, queued As %String) As %Boolean [ Private ]
{
    Set deletion = ##class(isc.bytehunter.data.Deletion).%OpenId(deletionId, 0)
    Quit:'$isobject(deletion) 0
    If (deletion.Status = "queued") && (deletion.StartTime ]] queued) {
        Quit 0
    }
    // its own process gone, or (a process ID used again after a restart) no deletion holding the lock
    Set job = deletion.JobId, gone = (job '= "") && '$data(^$JOB(job))
    If 'gone {
        Quit:..IsRunning() 0
        // the lock is free: finished in the meantime, or stale
        Quit:$$$ISERR(deletion.%Reload()) 0
    }
    If (deletion.Status '= "running") && (deletion.Status '= "queued") {
        Quit 0
    }
    Set deletion.Status = "failed", deletion.EndTime = $zdatetime($horolog, 3)
    Set deletion.Message = "Its process ended before it finished (IRIS restarted, or the process was stopped). What it deleted is recorded and can be restored."
    Quit $$$ISOK(deletion.%Save())
}

/// Ask a running deletion to stop after its current batch
ClassMethod Cancel(deletionId As %String) As %Status
{
    Set deletion = ##class(isc.bytehunter.data.Deletion).%OpenId(deletionId, , .sc)
    Quit:$$$ISERR(sc) sc
    Quit:(deletion.Status'="running")&&(deletion.Status'="queued") $$$ERROR($$$GeneralError, "Deletion "_deletionId_" is not running")
    Set deletion.CancelRequested = 1
    Quit deletion.%Save()
}

ClassMethod Create(findingId As %String, checkOnly As %Boolean, export As %Boolean, Output deletionId As %String) As %Status [ Private ]
{
    Set deletionId = ""
    Quit:'..Enabled() $$$ERROR($$$GeneralError, "Deleting orphans is switched off (setting CleanupEnabled)")
    Quit:'$system.Security.Check(..#RESOURCE, "USE") $$$ERROR($$$GeneralError, "Deleting orphans requires the "_..#RESOURCE_":USE privilege")
    Quit:..IsRunning() $$$ERROR($$$GeneralError, "A deletion is already running")
    Set finding = ##class(isc.bytehunter.data.OrphanFinding).%OpenId(findingId)
    Quit:'$isobject(finding) $$$ERROR($$$GeneralError, "Finding "_findingId_" not found")
    Set why = ..NotDeletable(finding)
    Quit:why'="" $$$ERROR($$$GeneralError, why)
    Set deletion = ##class(isc.bytehunter.data.Deletion).%New()
    Set deletion.Finding = findingId, deletion.Scan = finding.Scan.%Id()
    Set deletion.Analyzer = finding.Analyzer, deletion.Kind = finding.Kind, deletion.Target = finding.Target
    Set deletion.Namespace = finding.Namespace, deletion.Database = finding.Database
    Set deletion.CheckOnly = ''checkOnly, deletion.Export = ''export && 'checkOnly
    // room for the exports: the finding's size (at least: bodies count without their streams) and the reserve
    If deletion.Export {
        Set folder = ..ExportFolder()
        If '##class(%File).CreateDirectoryChain(folder) {
            Quit $$$ERROR($$$GeneralError, "Cannot create the export folder "_folder)
        }
        Set free = ..FreeMB(folder), reserve = +##class(isc.bytehunter.Config).Get("CleanupExportMinFreeMB"), need = finding.Bytes / 1048576 + reserve
        If (free'="") && (free<need) {
            Quit $$$ERROR($$$GeneralError, "Not enough free space for the exports in "_folder_": "_$fnumber(free, ",", 0)_" MB free, at least "_$fnumber(need, ",", 0)_" MB needed (the finding's size and the "_reserve_" MB to keep free, CleanupExportMinFreeMB)")
        }
    }
    Set sc = deletion.%Save()
    Set:$$$ISOK(sc) deletionId = deletion.%Id()
    Quit sc
}

ClassMethod Fail(deletionId As %String, message As %String) [ Private ]
{
    Set deletion = ##class(isc.bytehunter.data.Deletion).%OpenId(deletionId)
    Quit:'$isobject(deletion)
    Set deletion.Status = "failed", deletion.Message = message, deletion.EndTime = $zdatetime($horolog, 3)
    Do deletion.%Save()
}

/// Delete into an existing (queued) deletion
ClassMethod Execute(deletionId As %String, verbose As %Boolean = 0) As %Status
{
    Lock +^isc.bytehunter.Deletion:..#LOCKWAIT
    If '$test {
        Do ..Fail(deletionId, "A deletion is already running")
        Quit $$$ERROR($$$GeneralError, "A deletion is already running")
    }
    Set cleaner = ..%New()
    Set cleaner.Verbose = verbose
    Set sc = cleaner.Go(deletionId)
    // the staging global, should an export have stopped with it taken
    Do ##class(isc.bytehunter.orphans.Analyzer).Unstage()
    Lock -^isc.bytehunter.Deletion
    Quit sc
}

Method Go(deletionId As %String) As %Status [ Private ]
{
    Set sc = $$$OK, keys = ##class(isc.bytehunter.data.Deletion).#KEYS
    Try {
        Set ..Deletion = ##class(isc.bytehunter.data.Deletion).%OpenId(deletionId, , .sc)
        $$$ThrowOnError(sc)
        Set deletion = ..Deletion
        Set deletion.Status = "running", deletion.StartTime = $zdatetime($horolog, 3), deletion.JobId = $job
        Do ..Progress(0, "Starting")
        Set finding = ##class(isc.bytehunter.data.OrphanFinding).%OpenId(deletion.Finding)
        $$$ThrowOnError($select($isobject(finding): $$$OK, 1: $$$ERROR($$$GeneralError, "Finding "_deletion.Finding_" no longer exists")))
        Set class = ##class(isc.bytehunter.orphans.Scanner).AnalyzerClass(deletion.Analyzer)
        If deletion.Export {
            Set folder = ..ExportFolder()
            $$$ThrowOnError(##class(%File).CreateDirectoryChain(folder) || $$$ERROR($$$GeneralError, "Cannot create the export folder "_folder))
            Set deletion.ExportFolder = folder
        }

        // exports in batches when the analyzer writes several candidates to one file
        Set size = $select(deletion.Export: $parameter(class, "EXPORTBATCH") \ 1, 1: 1)
        Set:size<1 size = 1
        Set limit = $select(deletion.Export&&(size>1): +$parameter(class, "EXPORTBYTES"), 1: 0)
        Set candidates = ##class(isc.bytehunter.data.OrphanScan).#CANDIDATES, scan = deletion.Scan, total = 0, key = ""
        For {
            Set key = $order(@candidates@(scan, deletion.Finding, key))
            Quit:key=""
            Set total = total + 1
        }
        Set (done, n, batch, batchBytes) = 0, key = ""
        For {
            Set key = $order(@candidates@(scan, deletion.Finding, key), 1, bytes)
            Quit:key=""
            Set done = done + 1
            // deleted already with another candidate (the batch of an HL7 message)
            Continue:$data(@keys@(deletionId, key))
            // every candidate when there are few (a deleted class has a handful of globals), else per batch
            If (total<=1000) || (done # ..#BATCH = 1) {
                Do ..Progress((done - 1) / total * 100, $select(deletion.CheckOnly: "Checking ", 1: "Deleting ")_$fnumber(done, ",")_" of "_$fnumber(total, ",")_" ("_key_")")
            }
            Kill reason
            If '$classmethod(class, "Verify", finding, key, bytes, .context, .reason) {
                Set @keys@(deletionId, key) = $listbuild("skipped", bytes, $get(reason))
                Set deletion.Skipped = deletion.Skipped + 1
                Continue
            }
            If deletion.CheckOnly {
                Set @keys@(deletionId, key) = $listbuild("would delete", bytes)
                Set deletion.Deleted = deletion.Deleted + 1, deletion.Bytes = deletion.Bytes + bytes
                Continue
            }
            Set batch(key) = bytes, batch = batch + 1, batchBytes = batchBytes + bytes
            If (batch >= size) || (limit && (batchBytes >= limit)) {
                Do ..Flush(finding, class, .batch, .n, .context)
                Set batchBytes = 0
            }
        }
        Do:batch ..Flush(finding, class, .batch, .n, .context)
        Set deletion.Status = "completed", deletion.EndTime = $zdatetime($horolog, 3)
        Do ..Progress(100, "Completed")
    } Catch ex {
        Set sc = ex.AsStatus()
        If $isobject(..Deletion) {
            Set cancelled = ##class(isc.bytehunter.data.Deletion).CancelRequestedGetStored(deletionId)
            Set ..Deletion.Status = $select(cancelled: "cancelled", 1: "failed")
            Set ..Deletion.Message = $select(cancelled: "Cancelled", 1: $system.Status.GetErrorText(sc))
            Set ..Deletion.EndTime = $zdatetime($horolog, 3)
            Do ..Deletion.%Save()
            Set:cancelled sc = $$$OK
        }
    }
    // what the analyzer kept for the check, also when the deletion stopped half way
    Try {
        If $data(class) && $isobject($get(finding)) {
            Do $classmethod(class, "Finish", finding, .context)
        }
    } Catch {
    }
    If $isobject(..Deletion) && '..Deletion.CheckOnly {
        Do ..Audit(..Deletion)
    }
    Quit sc
}

/// Export the checked candidates batch(key) = bytes to one file (no export, no delete), then delete them one
/// by one. A candidate that fails to delete is skipped, with the error.
Method Flush(finding As isc.bytehunter.data.OrphanFinding, class As %String, ByRef batch, ByRef n As %Integer, ByRef context) [ Private ]
{
    Set deletion = ..Deletion, deletionId = deletion.%Id(), keys = ##class(isc.bytehunter.data.Deletion).#KEYS, file = ""
    If deletion.Export {
        Set n = n + 1, extension = $parameter(class, "EXPORTEXTENSION")
        Set file = ##class(%File).NormalizeFilename("deletion-"_deletionId_"-"_n_$select(extension'="": "."_extension, 1: ""), deletion.ExportFolder)
        Kill list
        Set key = ""
        For {
            Set key = $order(batch(key))
            Quit:key=""
            Set list(key) = ""
        }
        $$$ThrowOnError($classmethod(class, "ExportBatch", finding, .list, file, .context))
        Set size = ..ExportSize(file), deletion.ExportBytes = deletion.ExportBytes + size
        // keep the reserve free: this batch is not deleted, and its export goes
        Set free = ..FreeMB(deletion.ExportFolder), reserve = +##class(isc.bytehunter.Config).Get("CleanupExportMinFreeMB")
        If (free '= "") && (free < reserve) {
            Do ..RemovePath(file)
            Set deletion.ExportBytes = deletion.ExportBytes - size
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Stopped: only "_$fnumber(free, ",", 0)_" MB left on the disk of the export folder, less than the "_reserve_" MB to keep free (CleanupExportMinFreeMB); the last batch was not deleted"))
        }
    }
    Set candidates = ##class(isc.bytehunter.data.OrphanScan).#CANDIDATES, scan = deletion.Scan, key = ""
    For {
        Set key = $order(batch(key), 1, bytes)
        Quit:key=""
        // deleted already, with another candidate of this batch
        Continue:$data(@keys@(deletionId, key))
        // recorded before it goes: should the process end right after, a restore still knows it
        Set @keys@(deletionId, key) = $listbuild("deleting", bytes, file)
        Set sc = $classmethod(class, "Delete", finding, key, .context)
        If $$$ISERR(sc) {
            Set @keys@(deletionId, key) = $listbuild("skipped", bytes, "deleting failed: "_$system.Status.GetOneErrorText(sc))
            Set deletion.Skipped = deletion.Skipped + 1
            Continue
        }
        Set @keys@(deletionId, key) = $listbuild("deleted", bytes, file)
        Set deletion.Deleted = deletion.Deleted + 1, deletion.Bytes = deletion.Bytes + bytes
        // what went with it: in the same export, recorded as deleted with this candidate
        Set others = $get(context("deleted with", key)), ptr = 0
        Kill context("deleted with", key)
        While $listnext(others, ptr, other) {
            Continue:$data(@keys@(deletionId, other))
            Set otherBytes = +$get(@candidates@(scan, deletion.Finding, other))
            Set @keys@(deletionId, other) = $listbuild("deleted", otherBytes, file, key)
            Set deletion.Deleted = deletion.Deleted + 1, deletion.Bytes = deletion.Bytes + otherBytes
        }
    }
    Kill batch
    Set batch = 0
}

/// Record progress; throws when the deletion was cancelled
Method Progress(percent As %Numeric, text As %String) [ Private ]
{
    If ##class(isc.bytehunter.data.Deletion).CancelRequestedGetStored(..Deletion.%Id()) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Cancelled"))
    }
    Set ..Deletion.Progress = percent \ 1
    Set ..Deletion.ProgressText = text
    $$$ThrowOnError(..Deletion.%Save())
    // in the terminal a line per 5%, and the first and last
    Set step = ..Deletion.Progress \ 5
    If ..Verbose && ((step '= ..Shown) || (percent = 0) || (percent = 100)) {
        Write $justify(..Deletion.Progress, 3), "% ", text, !
        Set ..Shown = step
    }
}

/// Free space in MB on the disk of <var>folder</var>, or of the nearest folder above it that exists; "" when it
/// cannot be told
ClassMethod FreeMB(folder As %String) As %String
{
    Set dir = ##class(%File).NormalizeDirectory(folder)
    For i = 1:1:50 {
        Quit:(dir="")||##class(%File).DirectoryExists(dir)
        Set dir = ##class(%File).ParentDirectoryName(dir)
    }
    Quit:dir="" ""
    Set sc = ##class(%File).GetDirectorySpace(dir, .free, .total, 1)
    Quit $select($$$ISOK(sc)&&($get(free)'=""): +free, 1: "")
}

/// Bytes of an export: a file, or a folder of copied files
ClassMethod ExportSize(path As %String) As %Integer
{
    // a folder first: on Windows %File.Exists is true for a folder too
    If '##class(%File).DirectoryExists(path) {
        Quit $select(##class(%File).Exists(path): ##class(%File).GetFileSize(path), 1: 0)
    }
    // with the folders below it (an interop export: nodes.gof and files/)
    Set rs = ##class(%ResultSet).%New("%File:FileSet"), bytes = 0
    Do rs.Execute(path, "*", , 1)
    While rs.Next() {
        Set bytes = bytes + $select(rs.Get("Type")="D": ..ExportSize(rs.Get("Name")), 1: rs.Get("Size"))
    }
    Quit bytes
}

/// paths(path) = "" for the exports of deletion <var>deletionId</var> in <var>folder</var>: deletion-<id>-<n>.gof
/// files, or folders deletion-<id>-<n> of copied files
ClassMethod ExportPaths(folder As %String, deletionId As %String, Output paths)
{
    Kill paths
    Quit:(folder="")||'##class(%File).DirectoryExists(folder)
    Set rs = ##class(%ResultSet).%New("%File:FileSet")
    Do rs.Execute(folder, "deletion-"_deletionId_"-*", , 1)
    While rs.Next() {
        Set paths(rs.Get("Name")) = ""
    }
}

/// Delete an export file, or a folder of copied files
ClassMethod RemovePath(path As %String) As %Boolean
{
    Quit:##class(%File).DirectoryExists(path) ##class(%File).RemoveDirectoryTree(path)
    Quit:##class(%File).Exists(path) ##class(%File).Delete(path)
    Quit 1
}

/// Delete the exports of a deletion: it can no longer be restored after that. Needs the right to delete;
/// written to the IRIS audit log.
ClassMethod DeleteExports(deletionId As %String) As %Status
{
    Quit:'..HasRight() $$$ERROR($$$GeneralError, "Deleting exports requires the "_..#RESOURCE_":USE privilege")
    Quit ..RemoveExports(deletionId, $username)
}

/// Delete the export files of a deletion, see DeleteExports; <var>by</var> is who asked ("task" for the daily task)
ClassMethod RemoveExports(deletionId As %String, by As %String) As %Status
{
    Do ..Reconcile()
    Set deletion = ##class(isc.bytehunter.data.Deletion).%OpenId(deletionId, , .sc)
    Quit:$$$ISERR(sc) sc
    Quit:'deletion.Export||deletion.CheckOnly $$$ERROR($$$GeneralError, "Deletion "_deletionId_" has no exports")
    Quit:deletion.ExportsRemoved'="" $$$ERROR($$$GeneralError, "The exports of deletion "_deletionId_" were deleted already, "_deletion.ExportsRemoved_" by "_deletion.ExportsRemovedBy)
    Quit:(deletion.Status="running")||(deletion.Status="queued") $$$ERROR($$$GeneralError, "Deletion "_deletionId_" is still running")
    Set folder = deletion.ExportFolder, files = 0
    Do ..ExportPaths(folder, deletionId, .paths)
    Set path = ""
    For {
        Set path = $order(paths(path))
        Quit:path=""
        Return:'..RemovePath(path) $$$ERROR($$$GeneralError, "Cannot delete the export "_path)
        Set files = files + 1
    }
    Set deletion.ExportsRemoved = $zdatetime($horolog, 3), deletion.ExportsRemovedBy = by
    Set sc = deletion.%Save()
    Set event = ..#AUDITEVENT
    Do $system.Security.Audit($piece(event, ","), $piece(event, ",", 2), $piece(event, ",", 3),
        {"deletion": (deletionId), "exportsRemoved": (files), "by": (by)}.%ToJSON(),
        "byte-hunter deleted the exports of deletion "_deletionId_" ("_files_" in "_folder_")")
    Quit sc
}

/// The daily task: delete the exports of deletions that started more than <var>days</var> days ago (0 keeps
/// them). Returns the number of deletions whose exports went.
ClassMethod PurgeExports(days As %Integer) As %Integer
{
    Quit:'days 0
    Do ..Reconcile()
    Set cutoff = $zdatetime($horolog - days, 3), count = 0
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID FROM isc_bytehunter_data.Deletion WHERE Export = 1 AND CheckOnly = 0 AND ExportsRemoved IS NULL"
        _ " AND StartTime < ? AND Status NOT IN ('running', 'queued')", cutoff)
    While rs.%Next() {
        Set:$$$ISOK(..RemoveExports(rs.ID, "task")) count = count + 1
    }
    Quit count
}

/// Set the export folder (the CleanupExportFolder setting; "" for the default): it must be an absolute path that
/// can be created and written to. Needs the right to delete; written to the IRIS audit log.
ClassMethod SetExportFolder(folder As %String) As %Status
{
    Quit:'..HasRight() $$$ERROR($$$GeneralError, "Setting the export folder requires the "_..#RESOURCE_":USE privilege")
    Set folder = $zstrip(folder, "<>W")
    If folder '= "" {
        Quit:'..IsAbsolute(folder) $$$ERROR($$$GeneralError, "The export folder must be a full path, not "_folder)
        Set folder = ##class(%File).NormalizeDirectory(folder)
        Quit:'##class(%File).CreateDirectoryChain(folder) $$$ERROR($$$GeneralError, "Cannot create the folder "_folder)
        Set test = ##class(%File).NormalizeFilename("byte-hunter-write-test.tmp", folder), file = ##class(%File).%New(test)
        Quit:'file.Open("WSN") $$$ERROR($$$GeneralError, "Cannot write to the folder "_folder)
        Do file.Close()
        Do ##class(%File).Delete(test)
    }
    Set sc = ##class(isc.bytehunter.Config).Set("CleanupExportFolder", folder)
    Quit:$$$ISERR(sc) sc
    Set event = ..#SWITCHEVENT
    Do $system.Security.Audit($piece(event, ","), $piece(event, ",", 2), $piece(event, ",", 3), {"exportFolder": (folder)}.%ToJSON(),
        "byte-hunter: export folder set to "_..ExportFolder())
    Quit $$$OK
}

/// Where exports go and how much room there is: folder, setting, freeMB, minFreeMB, exportsMB (of the deletions
/// whose exports still exist), retentionDays
ClassMethod ExportInfo() As %DynamicObject
{
    Set folder = ..ExportFolder()
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT SUM(ExportBytes) AS Total FROM isc_bytehunter_data.Deletion WHERE Export = 1 AND ExportsRemoved IS NULL")
    Set total = $select(rs.%Next(): +rs.Total, 1: 0)
    Quit {"folder": (folder), "setting": (##class(isc.bytehunter.Config).Get("CleanupExportFolder")), "freeMB": (..FreeMB(folder)),
        "minFreeMB": (+##class(isc.bytehunter.Config).Get("CleanupExportMinFreeMB")), "exportsMB": (total / 1048576),
        "retentionDays": (+##class(isc.bytehunter.Config).Get("CleanupExportRetentionDays"))}
}

/// A full path: X:\ or \\server on Windows, / elsewhere
ClassMethod IsAbsolute(path As %String) As %Boolean [ Private ]
{
    Quit:$zversion(1)=2 (path?1A1":"1(1"\",1"/").E)||($extract(path, 1, 2)="\\")
    Quit $extract(path)="/"
}

/// The folder for exports: the CleanupExportFolder setting, or an exports folder next to byte-hunter's database
ClassMethod ExportFolder() As %String
{
    Set folder = ##class(isc.bytehunter.Config).Get("CleanupExportFolder")
    Set:folder="" folder = ##class(%File).SubDirectoryName(##class(isc.bytehunter.collect.Namespaces).Resolve($namespace, "isc.bytehunter.Config"), "exports")
    Quit ##class(%File).NormalizeDirectory(folder)
}

/// Write the deletion to the IRIS audit log (when auditing and the event are enabled)
ClassMethod Audit(deletion As isc.bytehunter.data.Deletion) [ Private ]
{
    Set data = {"deletion": (deletion.%Id()), "finding": (deletion.Finding), "scan": (deletion.Scan), "kind": (deletion.Kind),
        "target": (deletion.Target), "namespace": (deletion.Namespace), "database": (deletion.Database), "status": (deletion.Status),
        "deleted": (deletion.Deleted), "skipped": (deletion.Skipped), "bytes": (deletion.Bytes), "exportFolder": (deletion.ExportFolder)}
    Set event = ..#AUDITEVENT
    // 1 when written; the row shows in %SYS.Audit only once IRIS writes its audit buffer, which can take a while
    Set deletion.Audited = ''$system.Security.Audit($piece(event, ","), $piece(event, ",", 2), $piece(event, ",", 3), data.%ToJSON(),
        "byte-hunter deleted "_deletion.Deleted_" orphans of "_deletion.Target_" ("_deletion.Kind_") in "_deletion.Database)
    Do deletion.%Save()
}

/// Put back what a deletion deleted, from its exports. Needs the right to delete. When all of it is back the
/// deletion is marked restored, so its finding can be checked and deleted again; written to the IRIS audit log.
/// A restore that fails in part can be tried again. Every try goes through all export files again, nothing is
/// taken for granted from an earlier try: what is gone is put back, what is back already and the same as in the
/// export counts as restored, and what is there with other data is refused.
ClassMethod Restore(deletionId As %String) As %Status
{
    Quit:'..HasRight() $$$ERROR($$$GeneralError, "Restoring requires the "_..#RESOURCE_":USE privilege")
    Do ..Reconcile()
    Set deletion = ##class(isc.bytehunter.data.Deletion).%OpenId(deletionId, , .sc)
    Quit:$$$ISERR(sc) sc
    Quit:deletion.CheckOnly $$$ERROR($$$GeneralError, "Deletion "_deletionId_" was a check: it deleted nothing")
    Quit:'deletion.Export $$$ERROR($$$GeneralError, "Deletion "_deletionId_" ran without an export: there is nothing to restore from")
    Quit:deletion.ExportsRemoved'="" $$$ERROR($$$GeneralError, "The exports of deletion "_deletionId_" were deleted "_deletion.ExportsRemoved_" by "_deletion.ExportsRemovedBy_": there is nothing to restore from")
    Quit:deletion.Status="restored" $$$ERROR($$$GeneralError, "Deletion "_deletionId_" was restored already, "_deletion.Restored_" by "_deletion.RestoredBy)
    If (deletion.Status="running") || (deletion.Status="queued") {
        Quit $$$ERROR($$$GeneralError, "Deletion "_deletionId_" is still running")
    }
    Set class = ##class(isc.bytehunter.orphans.Scanner).AnalyzerClass(deletion.Analyzer)
    // per export file: one file can hold many candidates
    Set keys = ##class(isc.bytehunter.data.Deletion).#KEYS, key = "", sc = $$$OK
    For {
        Set key = $order(@keys@(deletionId, key), 1, info)
        Quit:key=""
        // "deleting": recorded just before it went, by a deletion whose process ended then
        If (($list(info, 1)'="deleted") && ($list(info, 1)'="deleting")) || ($listget(info, 3)="") {
            Continue
        }
        Set files($list(info, 3), key) = ""
    }
    // before anything goes back: what must not be restored in part
    Try {
        Set refusal = $classmethod(class, "Preflight", deletion, .files)
    } Catch ex {
        Set refusal = "the check before restoring failed: "_$system.Status.GetErrorText(ex.AsStatus())
    }
    If refusal '= "" {
        Do ##class(isc.bytehunter.orphans.Analyzer).Unstage()
        Set deletion.Message = "Restoring "_$zdatetime($horolog, 3)_" by "_$username_" refused, nothing was put back: "_refusal
        Quit $system.Status.AppendStatus($$$ERROR($$$GeneralError, "Nothing was restored: "_refusal), deletion.%Save())
    }
    Set file = ""
    For {
        Set file = $order(files(file))
        Quit:file=""
        Kill list
        Merge list = files(file)
        Try {
            Set one = $classmethod(class, "RestoreBatch", deletion, .list, file)
        } Catch ex {
            Set one = ex.AsStatus()
        }
        Do ##class(isc.bytehunter.orphans.Analyzer).Unstage()
        Set sc = $system.Status.AppendStatus(sc, one)
    }
    If $$$ISOK(sc) {
        If (deletion.Message [ " failed in part ") || (deletion.Message [ " refused, nothing was put back") {
            Set deletion.Message = "Restored in full; an earlier try had put back only part of it"
        }
        Set deletion.Status = "restored", deletion.Restored = $zdatetime($horolog, 3), deletion.RestoredBy = $username
    } Else {
        Set deletion.Message = "Restoring "_$zdatetime($horolog, 3)_" by "_$username_" failed in part (try again to put back the rest): "_$system.Status.GetErrorText(sc)
    }
    Set saved = deletion.%Save()
    Set event = ..#AUDITEVENT
    Do $system.Security.Audit($piece(event, ","), $piece(event, ",", 2), $piece(event, ",", 3),
        {"deletion": (deletionId), "finding": (deletion.Finding), "restored": ($$$ISOK(sc))}.%ToJSON(),
        "byte-hunter restored deletion "_deletionId_" ("_deletion.Target_" in "_deletion.Database_")"_$select($$$ISOK(sc): "", 1: ", in part"))
    // AppendStatus of two OK statuses gives "1 ", which is OK but not equal to 1
    Set sc = $system.Status.AppendStatus(sc, saved)
    Quit $select($$$ISOK(sc): $$$OK, 1: sc)
}

}
