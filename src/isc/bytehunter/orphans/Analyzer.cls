/// Base class of the orphan analyzers. Run() marks what is still referenced and sweeps the storage
/// for what is not. Code that runs in an analysed namespace (after setting $namespace) may only call
/// methods of the analyzer's own class and % classes: byte-hunter is usually not installed there, and
/// inherited methods live in this class's routine.
Class isc.bytehunter.orphans.Analyzer Extends %RegisteredObject [ Abstract ]
{

/// Name used in options and findings
Parameter NAME;

/// Kinds of finding whose orphans this analyzer can delete, comma separated (see orphans.Cleaner)
Parameter DELETABLE;

/// Candidates per export file when deleting: 1 writes an export per candidate (Export), more writes
/// batches (ExportBatch, RestoreBatch)
Parameter EXPORTBATCH = 1;

/// With EXPORTBATCH: a file is also closed once its candidates add up to this many bytes ("" for no limit)
Parameter EXPORTBYTES;

/// Extension of the export files; "" when an export is a folder (file streams: copies of the files)
Parameter EXPORTEXTENSION = "gof";

/// Where exports are staged: in IRISTEMP, so staging grows neither byte-hunter's database nor the journal
Parameter STAGING = "^IRIS.Temp.isc.bytehunter.Export";

/// Where exports were staged before 0.17.0: files written then still import there
Parameter OLDSTAGING = "^isc.bytehunter.Export";

/// Seconds to wait for the staging global while another process (a deletion, a restore) uses it
Parameter STAGINGWAIT = 300;

Property Scanner As isc.bytehunter.orphans.Scanner;

/// Part of the overall progress this analyzer covers
Property From As %Numeric;

Property To As %Numeric;

Method %OnNew(scanner As isc.bytehunter.orphans.Scanner, from As %Numeric = 0, to As %Numeric = 100) As %Status [ Private, ServerOnly = 1 ]
{
    Set ..Scanner = scanner, ..From = from, ..To = to
    Quit $$$OK
}

Method Run() As %Status [ Abstract ]
{
}

/// <var>fraction</var> 0-1 of this analyzer's work done; throws when the scan was cancelled
Method Progress(fraction As %Numeric, text As %String)
{
    Do ..Scanner.Progress(..From + ((..To - ..From) * fraction), text)
}

Method ScanId() As %String
{
    Quit ..Scanner.Scan.%Id()
}

/// Namespaces to judge: the scan's list, or "" for all
Method Namespaces() As %String
{
    Quit ..Scanner.Scan.Namespaces
}

/// The namespaces, other than those in <var>skip</var>, that resolve one of the places in
/// <var>wanted</var>(key) = location to the same database: read(namespace) = that location. A reference holds
/// a global name, which resolves in the namespace of the reference: no other namespace can point there.
ClassMethod Seeing(ByRef wanted, ByRef skip, Output read)
{
    Kill read
    $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.all))
    Set ns = ""
    For {
        Set ns = $order(all(ns))
        Quit:ns=""
        Continue:$data(skip(ns))
        Set key = ""
        For {
            Set key = $order(wanted(key), 1, location)
            Quit:key=""
            If ..Key(ns, location) = key {
                Set read(ns) = location
                Quit
            }
        }
    }
}

/// On verbose runs: which other namespaces are read, and why
Method ShowRelated(what As %String, ByRef read)
{
    Quit:'..Scanner.Verbose
    Set ns = "", list = ""
    For {
        Set ns = $order(read(ns), 1, location)
        Quit:ns=""
        Set list = list _ $select(list="": "", 1: ", ") _ ns _ " (" _ location _ ")"
    }
    Write "     Also reading for the ", what, " of ", ..Namespaces(), ": ", $select(list="": "none", 1: list), !
}

Method MinAgeDays() As %Integer
{
    Quit ..Scanner.Scan.MinAgeDays
}

/// Store a finding. The candidates in ^||bh.o("cand", <var>source</var>, key) = bytes move to the scan's
/// candidate list. Returns the finding's id, "" when there is nothing to report.
Method AddFinding(kind As %String, namespace As %String, database As %String, target As %String, count As %Integer, unproven As %Integer, bytes As %String, sizeExact As %Boolean, confidence As %String, ageProof As %String, notes As %String, source As %String) As %String
{
    Quit:'count&&'unproven ""
    Set finding = ##class(isc.bytehunter.data.OrphanFinding).%New()
    Do finding.ScanSetObjectId(..ScanId())
    Set finding.Analyzer = ..#NAME
    Set finding.Kind = kind
    Set finding.Namespace = namespace
    Set finding.Database = database
    Set finding.Target = target
    Set finding.Orphans = count
    Set finding.Unproven = unproven
    Set finding.Bytes = bytes
    Set finding.SizeExact = sizeExact
    Set finding.Confidence = confidence
    Set finding.AgeProof = ageProof
    Set finding.Notes = notes
    $$$ThrowOnError(finding.%Save())
    Set candidates = ##class(isc.bytehunter.data.OrphanScan).#CANDIDATES
    Merge @candidates@(..ScanId(), finding.%Id()) = ^||bh.o("cand", source)
    Kill ^||bh.o("cand", source)
    Quit finding.%Id()
}

/// Add <var>text</var> to the scan's message, for what a completed scan could not look at
Method Note(text As %String)
{
    Set scan = ..Scanner.Scan
    Set scan.Message = scan.Message _ $select(scan.Message="": "", 1: " ") _ text
}

/// Bytes per object of <var>class</var> in <var>namespace</var>, from the scan's snapshot: the
/// class's allocated space divided by its objects. "" when the snapshot has no count for it.
Method BytesPerObject(namespace As %String, class As %String) As %String
{
    Set snapshot = ..Scanner.Scan.Snapshot
    Quit:snapshot="" ""
    &sql(SELECT AllocatedMB, ObjectCount INTO :mb, :objects FROM isc_bytehunter_data.ClassStat
         WHERE Snapshot = :snapshot AND Namespace = :namespace AND ClassName = :class)
    Quit:(SQLCODE'=0)||(+$get(objects)=0) ""
    Quit mb * 1048576 / objects
}

/// "directory key|location": the physical place of <var>location</var> as <var>namespace</var> sees it
ClassMethod Key(namespace As %String, location As %String) As %String
{
    Set global = ##class(isc.bytehunter.collect.Classes).GlobalName(location)
    Quit:global="" ""
    Set dir = ##class(isc.bytehunter.collect.Namespaces).Resolve(namespace, global)
    Quit:dir="" ""
    Quit ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(dir) _ "|" _ location
}

/// Bytes stored for <var>id</var> in the global at <var>ref</var>: its node and any nodes below it
/// (array and list properties of an object, the chunks of a stream). <var>value</var>: the node's value.
ClassMethod ObjectBytes(ref As %String, id As %String, value As %String) As %Integer
{
    Set bytes = $length(value)
    Quit:$data(@ref@(id))<10 bytes
    Set node = $name(@ref@(id)), depth = $qlength(node)
    For {
        Set node = $query(@node)
        Quit:(node="")||($qlength(node)<=depth)||($qsubscript(node, depth)'=id)
        Set bytes = bytes + $length($get(@node))
    }
    Quit bytes
}

/// Local time minus the minimum age, as stored in data.CounterHistory
Method CutoffLocal() As %TimeStamp
{
    Quit ..Scanner.Scan.Cutoff
}

/// UTC time minus the minimum age, for timestamps stored in UTC (interoperability)
Method CutoffUTC() As %TimeStamp
{
    Set now = $ztimestamp
    Quit $zdatetime(($piece(now, ",") - ..MinAgeDays()) _ "," _ ($piece(now, ",", 2) \ 1), 3)
}


/// Deleting (see orphans.Cleaner): check one candidate again just before it is deleted, with the scan's
/// own test. True when it may still go; else <var>reason</var> says why not. <var>bytes</var> is what the
/// scan recorded for it, <var>context</var> is kept for all candidates of one deletion (for caching).
ClassMethod Verify(finding As isc.bytehunter.data.OrphanFinding, key As %String, bytes As %String, ByRef context, Output reason As %String) As %Boolean
{
    Set reason = "this analyzer cannot delete"
    Quit 0
}

/// Write a copy of one candidate to <var>file</var>, from which Restore puts it back
ClassMethod Export(finding As isc.bytehunter.data.OrphanFinding, key As %String, file As %String, ByRef context) As %Status
{
    Quit $$$ERROR($$$GeneralError, "This analyzer cannot export")
}

/// Delete one candidate. When that deletes other candidates of the finding with it (the batch of an HL7
/// message), set context("deleted with", key) to a list of their keys: the Cleaner records them as deleted.
ClassMethod Delete(finding As isc.bytehunter.data.OrphanFinding, key As %String, ByRef context) As %Status
{
    Quit $$$ERROR($$$GeneralError, "This analyzer cannot delete")
}

/// Put back a candidate deleted by <var>deletion</var> from its export <var>file</var>
ClassMethod Restore(deletion As isc.bytehunter.data.Deletion, key As %String, file As %String) As %Status
{
    Quit $$$ERROR($$$GeneralError, "This analyzer cannot restore")
}

/// Called once a deletion is done (or stopped), to clean up what Verify kept for it
ClassMethod Finish(finding As isc.bytehunter.data.OrphanFinding, ByRef context)
{
}

/// Export nodes(key, n) = $lb(extended reference, class, id), each with everything below it, to one GOF
/// <var>file</var>, staged as ("ref", key, n) = the list and ("data", key, n) = the node
ClassMethod ExportNodes(ByRef nodes, file As %String) As %Status
{
    Set sc = ..Stage()
    Quit:$$$ISERR(sc) sc
    Try {
        Set staging = ..Staging(), key = ""
        For {
            Set key = $order(nodes(key))
            Quit:key=""
            Set n = ""
            For {
                Set n = $order(nodes(key, n), 1, info)
                Quit:n=""
                Set @staging@("ref", key, n) = info
                // a file (copied next to the export, see Interop): only its entry
                Continue:$listget(info, 4)="file"
                Merge @staging@("data", key, n) = @$list(info, 1)
            }
        }
        Set sc = ..WriteStaging(file)
    } Catch ex {
        Do ..Unstage()
        Set sc = ex.AsStatus()
    }
    Quit sc
}

/// Take the staging global for this process and empty it. One process at a time: a deletion and a restore
/// (or two restores) running together would otherwise empty and fill each other's staging, and an export
/// would hold the wrong data. Unstage gives it back.
ClassMethod Stage() As %Status
{
    If '$get(^||bh.staging) {
        Lock +@..Staging():..#STAGINGWAIT
        If '$test {
            Quit $$$ERROR($$$GeneralError, "Another deletion or restore has been using the staging global for more than "_..#STAGINGWAIT_" seconds: try again later")
        }
        Set ^||bh.staging = 1
    }
    Kill @..Staging(), @..Staging(1)
    Quit $$$OK
}

/// The staging global by extended reference into IRISTEMP's database; <var>old</var>: the one exports
/// before 0.17.0 used
ClassMethod Staging(old As %Boolean = 0) As %String
{
    Quit "^|""^^" _ ..TempDirectory() _ """|" _ $extract($select(old: ..#OLDSTAGING, 1: ..#STAGING), 2, *)
}

/// The directory of the database the staging global maps to (IRISTEMP)
ClassMethod TempDirectory() As %String
{
    Quit $piece(##class(%SYS.Namespace).GetGlobalDest($namespace, $extract(..#STAGING, 2, *)), "^", 2)
}

/// Write the staging global to a GOF <var>file</var> (format 7, without display), then empty it. GOF reads
/// database blocks, so this goes through IRISTEMP's database, not the namespace.
ClassMethod WriteStaging(file As %String) As %Status
{
    Set sc = ##class(%Library.Global).Export("^^" _ ..TempDirectory(), $extract(..#STAGING, 2, *), file, 7, , "-d")
    Do ..Unstage()
    Quit:$$$ISERR(sc) sc
    Quit:##class(%File).GetFileSize(file)<=0 $$$ERROR($$$GeneralError, "The export to "_file_" is empty")
    Quit $$$OK
}

/// Import an export <var>file</var> into IRISTEMP's database; <var>staged</var> is the global it went to
/// (Staging(), or Staging(1) for files written before 0.17.0). Unstage when done.
ClassMethod Unpack(file As %String, Output staged As %String) As %Status
{
    Set staged = "", sc = ..Stage()
    Quit:$$$ISERR(sc) sc
    Set sc = ##class(%Library.Global).Import("^^" _ ..TempDirectory(), "*", file, 7)
    Set staged = $select($data(@..Staging()): ..Staging(), 1: ..Staging(1))
    Quit sc
}

/// Empty the staging global and give it back, when this process has it (see Stage)
ClassMethod Unstage()
{
    Quit:'$get(^||bh.staging)
    Kill @..Staging(), @..Staging(1)
    Lock -@..Staging()
    Kill ^||bh.staging
}

/// Put the nodes of the candidates keys(key) = "" back from an ExportNodes <var>file</var>. A node that exists
/// again is left alone: when it holds exactly what the export holds (put back by a restore that stopped half
/// way, tried again) it counts as restored, otherwise it is an error. Returns rebuild(class, id) for the
/// objects among them, whose indexes need building.
/// A shared node, $lb(reference, "", "", "shared", users, prefix), is one several objects use (a segment of
/// HL7 messages), with its users below it at prefix (a list of subscripts): when it is gone it comes back with
/// only these users, and when it is there these users are added to it. A file, $lb(path, "", "", "file", copy),
/// is left to the analyzer: files(key, n) = that list.
ClassMethod RestoreNodes(file As %String, ByRef keys, Output rebuild, Output files) As %Status
{
    Kill rebuild, files
    Set sc = ..Unpack(file, .staged)
    If $$$ISERR(sc) {
        Do ..Unstage()
        Quit sc
    }
    Try {
        Set key = ""
        For {
            Set key = $order(keys(key))
            Quit:key=""
            Set n = ""
            For {
                Set n = $order(@staged@("ref", key, n), 1, info)
                Quit:n=""
                Set ref = $list(info, 1), data = $name(@staged@("data", key, n))
                If $listget(info, 4) = "file" {
                    Set files(key, n) = info
                    Continue
                }
                If $listget(info, 4) = "shared" {
                    Set users = $list(info, 5), prefix = $list(info, 6)
                    If '$data(@ref) {
                        Merge @ref = @data
                        Kill @..Below(ref, prefix)
                    }
                    Set ptr = 0
                    While $listnext(users, ptr, user) {
                        Set @..Below(ref, prefix, user) = $get(@..Below(data, prefix, user))
                    }
                    Continue
                }
                // an object in the export of two candidates of this file: put back once
                Continue:$data(restored(ref))
                If $data(@ref) {
                    If '..Same(ref, data) {
                        Set sc = $system.Status.AppendStatus(sc, $$$ERROR($$$GeneralError, ref_" exists again: not restored"))
                        Continue
                    }
                } Else {
                    Merge @ref = @data
                }
                Set restored(ref) = ""
                Set:$listget(info, 2)'="" rebuild($list(info, 2), $list(info, 3)) = ""
            }
        }
    } Catch ex {
        Set sc = $system.Status.AppendStatus(sc, ex.AsStatus())
    }
    Do ..Unstage()
    Quit sc
}

/// The nodes <var>a</var> and <var>b</var> hold the same: the same value and the same nodes below them, with the
/// same values
ClassMethod Same(a As %String, b As %String) As %Boolean
{
    Quit:$data(@a)'=$data(@b) 0
    If ($data(@a) # 10) && (@a '= @b) {
        Quit 0
    }
    Set x = ..Next(a, a), y = ..Next(b, b)
    While x '= "" {
        If (y = "") || (..Relative(x, a) '= ..Relative(y, b)) || (@x '= @y) {
            Return 0
        }
        Set x = ..Next(x, a), y = ..Next(y, b)
    }
    Quit y = ""
}

/// The node after <var>node</var> with a value, within <var>root</var> and below it; "" past them
ClassMethod Next(node As %String, root As %String) As %String [ Private ]
{
    Set node = $query(@node)
    Quit $select(node="": "", $name(@node, $qlength(root))=$name(@root): node, 1: "")
}

/// The subscripts of <var>node</var> below <var>root</var>, as a list
ClassMethod Relative(node As %String, root As %String) As %List [ Private ]
{
    Set list = ""
    For i = $qlength(root)+1:1:$qlength(node) {
        Set list = list _ $listbuild($qsubscript(node, i))
    }
    Quit list
}

/// The files <var>a</var> and <var>b</var> have the same content
ClassMethod SameFile(a As %String, b As %String) As %Boolean
{
    Set x = ##class(%Stream.FileBinary).%New(), y = ##class(%Stream.FileBinary).%New()
    If (##class(%File).GetFileSize(a) '= ##class(%File).GetFileSize(b)) || $$$ISERR(x.LinkToFile(a)) || $$$ISERR(y.LinkToFile(b)) {
        Quit 0
    }
    While 'x.AtEnd {
        Set length = 32000, chunk = x.Read(.length)
        Quit:chunk=""
        Set length = $length(chunk)
        If y.Read(.length) '= chunk {
            Return 0
        }
    }
    Quit 1
}

/// Why the candidates of <var>finding</var> are no longer where the scan found them, "" when they are:
/// <var>dirKey</var> is the database the namespace maps them to now (see Key). A mapping changed since the
/// scan would point the deletion at another database, where the scan's age proof does not hold.
ClassMethod Moved(finding As isc.bytehunter.data.OrphanFinding, dirKey As %String) As %String
{
    Do ##class(isc.bytehunter.collect.Databases).Directories(, .names)
    Set db = $get(names(dirKey))
    Quit $select(db=finding.Database: "",
        1: "namespace "_finding.Namespace_" now maps them to "_$select(db="": dirKey, 1: "database "_db)_", not to "_finding.Database_" as at the scan: scan again")
}

/// Copy the nodes below <var>from</var> to <var>to</var> that do not exist there (with their values); a node
/// that exists keeps its value. A restore with this puts back what was deleted and keeps what came since.
ClassMethod MergeMissing(from As %String, to As %String)
{
    If ($data(@from) # 10) && '($data(@to) # 10) {
        Set @to = @from
    }
    Set node = ..Next(from, from)
    While node '= "" {
        Set target = ..Below(to, ..Relative(node, from))
        Set:'($data(@target)#10) @target = @node
        Set node = ..Next(node, from)
    }
}

/// The node below <var>ref</var> at the subscripts in <var>prefix</var> (a list), and <var>user</var> below that
ClassMethod Below(ref As %String, prefix As %List, user As %String = "") As %String
{
    Set ptr = 0
    While $listnext(prefix, ptr, subscript) {
        Set ref = $name(@ref@(subscript))
    }
    Quit:user="" ref
    Quit $name(@ref@(user))
}

/// Why the orphans of <var>finding</var> cannot be deleted although its kind can, "" when they can
ClassMethod Refuse(finding As isc.bytehunter.data.OrphanFinding) As %String
{
    Quit ""
}

/// Why nothing of <var>deletion</var> may be put back, "" when it may: checked once before a restore puts back
/// anything, for what must not come back in part (the globals of a class). <var>files</var>(file, key) = "":
/// every export file of the deletion with its candidates, also those an earlier try put back (a restore goes
/// through all of them every time).
ClassMethod Preflight(deletion As isc.bytehunter.data.Deletion, ByRef files) As %String
{
    Quit ""
}

/// Write a copy of the candidates keys(key) = "" to one <var>file</var>. Without EXPORTBATCH there is one
/// candidate per file: Export.
ClassMethod ExportBatch(finding As isc.bytehunter.data.OrphanFinding, ByRef keys, file As %String, ByRef context) As %Status
{
    Set key = $order(keys(""))
    Quit:(key="")||($order(keys(key))'="") $$$ERROR($$$GeneralError, "This analyzer exports one candidate per file")
    Quit ..Export(finding, key, file, .context)
}

/// Put back the candidates keys(key) = "" deleted by <var>deletion</var>, from their export <var>file</var>
ClassMethod RestoreBatch(deletion As isc.bytehunter.data.Deletion, ByRef keys, file As %String) As %Status
{
    Set sc = $$$OK, key = ""
    For {
        Set key = $order(keys(key))
        Quit:key=""
        Set sc = $system.Status.AppendStatus(sc, ..Restore(deletion, key, file))
    }
    Quit sc
}

}
