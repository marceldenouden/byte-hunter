/// Analyzer C: global streams that nothing refers to any more.
/// <ul>
/// <li><b>unreferenced-stream:</b> streams in a stream global (the stream location of a class, or
/// ^CacheStream) that no object in any namespace refers to. High confidence when the global belongs to
/// one extent, medium for ^CacheStream and globals that several extents, or only references, use.</li>
/// <li><b>orphan-body-stream:</b> streams that only message bodies the interop analyzer found orphaned in
/// this scan refer to. They are not part of the bodies' own size.</li>
/// </ul>
/// The references come from isc.bytehunter.orphans.References, read once per scan. Keyed by database and
/// location, so a global several namespaces share is judged with all their references. A global some
/// references could not be read for is not judged. With a namespace filter only the references of the judged
/// namespaces and of those that resolve one of the stream globals they judge to the same database are read:
/// a reference in any other namespace cannot point to a stream there.
/// Age: a stream ID at or below its global's counter at the cutoff (data.CounterHistory). Stream IDs come
/// from $sequence, which reserves a range of IDs per process, so a process that reserved IDs before the
/// cutoff and saves a stream with one of them after it gets a stream that counts as old.
/// Size: the stored length of the stream's nodes; chunks are stored compressed.
Class isc.bytehunter.orphans.GlobalStreams Extends isc.bytehunter.orphans.Analyzer
{

Parameter NAME = "global-streams";

/// Streams only orphaned bodies hold are not deleted on their own: they go with the bodies (see Refuse)
Parameter DELETABLE = "unreferenced-stream";

/// Streams per export file when deleting, and at most about this many bytes
Parameter EXPORTBATCH = 1000;

Parameter EXPORTBYTES = 104857600;

/// Where standalone global streams go
Parameter SHARED = "^CacheStream";

/// Streams between progress updates (and cancel checks)
Parameter BATCH = 100000;

/// Unjudged stream globals listed in the scan's message
Parameter MAXUNJUDGED = 10;

Method Run() As %Status
{
    Set sc = $$$OK
    Try {
        Kill ^||bh.o
        Do ##class(isc.bytehunter.collect.Databases).Directories(, .names)
        Set references = ..Scanner.References
        Do references.Mark($this, 0, 0.7)

        // sweep the stream globals in non-system databases that a judged namespace sees
        Set key = "", count = 0
        For {
            Set key = $order(^||bh.r("seen", key))
            Quit:key=""
            Set count = count + 1
        }
        Set started = $zhorolog
        Set (done, unjudged) = 0, judge = ..Namespaces(), (skipped, lastDb) = ""
        For {
            Set key = $order(^||bh.r("seen", key))
            Quit:key=""
            Set done = done + 1
            Set db = $get(names($piece(key, "|"))), location = $piece(key, "|", 2, *)
            If (db="") || ##class(isc.bytehunter.collect.Databases).IsSystem(db) {
                Continue
            }
            Set ns = ..FirstJudged(key, judge)
            Continue:ns=""
            Set why = ..Unjudged(key, location, references)
            If why '= "" {
                Set unjudged = unjudged + 1
                Set:unjudged<=..#MAXUNJUDGED skipped = skipped _ $select(skipped="": "", 1: "; ") _ location _ " in " _ db _ " (" _ why _ ")"
                Continue
            }
            // most classes never store a stream
            Set ref = "^|""" _ ns _ """|" _ $extract(location, 2, *)
            Continue:$data(@ref)<10
            Do:db'=lastDb ..Progress(0.7 + (done / count * 0.3), "Checking the streams in "_db)
            Set lastDb = db
            Do ..Sweep(key, ns, db, location, ref, 0.7 + (done / count * 0.3))
        }
        Write:..Scanner.Verbose "Global streams: checking streams ", $fnumber($zhorolog - started, "", 1), " s", !
        Set:unjudged>..#MAXUNJUDGED skipped = skipped _ "; and " _ (unjudged - ..#MAXUNJUDGED) _ " more"
        Do:skipped'="" ..Note("Global streams not judged: "_skipped)
        Do ..Progress(1, "Global streams done")
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Kill ^||bh.o
    Quit sc
}

/// The first judged namespace that sees the stream global <var>key</var>, "" when none does
Method FirstJudged(key As %String, judge As %String) As %String [ Private ]
{
    Set ns = ""
    For {
        Set ns = $order(^||bh.r("seen", key, ns))
        Quit:ns=""
        Return:(judge="")||((","_judge_",")[(","_ns_",")) ns
    }
    Quit ""
}

/// Why the stream global <var>key</var> cannot be judged, "" when it can
Method Unjudged(key As %String, location As %String, references As isc.bytehunter.orphans.References) As %String [ Private ]
{
    Quit:$data(^||bh.r("notsure", key), why) "the references of "_why
    Set ns = ""
    For {
        Set ns = $order(references.Failed(ns), 1, error)
        Quit:ns=""
        Return:..Key(ns, location)=key "namespace "_ns_" could not be read: "_error
    }
    Quit ""
}

/// Walk the streams of one global: referenced, held only by orphan bodies, old enough, or too young to tell
Method Sweep(key As %String, ns As %String, db As %String, location As %String, ref As %String, fraction As %Numeric) [ Private ]
{
    Set cutoff = ..CutoffLocal()
    Set limit = ##class(isc.bytehunter.data.CounterHistory).ProvenBefore(db, location, cutoff)
    Set (count, unproven, bytes, held, heldBytes, seen) = 0, heldConfidence = "high"
    Set id = ""
    For {
        Set value = ""
        Set id = $order(@ref@(id), 1, value)
        Quit:id=""
        Set seen = seen + 1
        Do:(seen # ..#BATCH = 0) ..Progress(fraction, "Checking the streams in "_location_" in "_db_": "_$fnumber(seen, ","))
        Continue:$data(^||bh.r("mark", key, id))
        If $data(^||bh.r("hold", key, id), body) {
            Set size = ..ObjectBytes(ref, id, value)
            Set ^||bh.o("cand", "held", id) = size, held = held + 1, heldBytes = heldBytes + size
            Set classes($list(body, 1)) = $get(classes($list(body, 1))) + 1
            Set:$list(body, 2)'="high" heldConfidence = "medium"
            Continue
        }
        If (limit '= "") && (id ? 1.N) && (id <= limit) {
            Set size = ..ObjectBytes(ref, id, value)
            Set ^||bh.o("cand", "free", id) = size, count = count + 1, bytes = bytes + size
        } Else {
            Set unproven = unproven + 1
        }
    }

    // who writes to this global
    Set (writer, writers) = "", extents = 0
    For {
        Set writer = $order(^||bh.r("writers", key, writer), 1, info)
        Quit:writer=""
        Set class = $list(info, 1)
        Set extents = extents + 1
        Set:extents<=5 writers = writers _ $select(writers="": "", 1: ", ") _ class
    }
    Set:extents>5 writers = writers _ " and " _ (extents - 5) _ " more"
    Set shared = (location = ..#SHARED)
    Set confidence = $select(shared||(extents'=1): "medium", 1: "high")
    Set size = " Size: the stored length of their nodes; streams are stored compressed."
    Set notes = $select(shared: "^CacheStream holds the standalone global streams of all classes in this database. A stream that is saved on its own"
            _ " and then assigned to a stream property is copied into the class's own stream global, and the original stays here.",
        extents: "The stream global of " _ writers _ ".",
        1: "No class names this global as its stream location; references point to it.")
        _ " No object in a namespace that sees it refers to these streams" _ $select(shared: ", nor does a message header.", 1: ".") _ size
    Set proof = $select(limit="": "None: the counter history of "_location_" does not reach back to "_cutoff_" yet",
        1: "IDs at or below "_limit_" were handed out before "_cutoff_": value of "_location_" then, from the counter history."
            _ " Stream IDs come from $sequence, which reserves a few IDs per process: a process that reserved an ID then and saved its stream later counts too")
    Do ..AddFinding("unreferenced-stream", ns, db, location, count, unproven, bytes, 1, confidence, proof, notes, "free")

    Set (class, list) = ""
    For {
        Set class = $order(classes(class), 1, streams)
        Quit:class=""
        Set list = list _ $select(list="": "", 1: ", ") _ class _ " (" _ $fnumber(streams, ",") _ ")"
    }
    Do ..AddFinding("orphan-body-stream", ns, db, location, held, 0, heldBytes, 1, heldConfidence,
        "Held only by message bodies this scan found orphaned, which are proven older than the minimum age",
        "Streams that only orphaned message bodies refer to: " _ list _ ". They are not part of the bodies' own size,"
        _ " and are freed when the bodies are deleted with their streams." _ size, "held")
    Kill ^||bh.o("cand")
}

/// Deleting (see orphans.Cleaner): the streams of orphaned bodies belong to bodies that still exist
ClassMethod Refuse(finding As isc.bytehunter.data.OrphanFinding) As %String
{
    Quit:finding.Kind'="orphan-body-stream" ""
    Quit "These streams belong to message bodies that still exist: delete the bodies (their body-without-header finding) and the streams go with them"
}

/// Check one stream again. Once per deletion, the references to the finding's stream global are read again
/// (References:Check), in every namespace that sees it in this database; references from orphaned bodies
/// count too. The global must still map to the finding's database. Then the stream must still exist, still have the size the scan measured, and nothing may refer
/// to it.
ClassMethod Verify(finding As isc.bytehunter.data.OrphanFinding, key As %String, bytes As %String, ByRef context, Output reason As %String) As %Boolean
{
    Set reason = ""
    If '$data(context("ready")) {
        Set location = finding.Target, context("key") = ..Key(finding.Namespace, location)
        If context("key") = "" {
            Set context("ready") = location_" is not in a local database in "_finding.Namespace
        } Else {
            Set context("ready") = ..Moved(finding, $piece(context("key"), "|"))
        }
        If context("ready") = "" {
            Set dir = ##class(isc.bytehunter.collect.Namespaces).Resolve(finding.Namespace, ##class(isc.bytehunter.collect.Classes).GlobalName(location))
            Set context("ref") = "^|""^^" _ dir _ """|" _ $extract(location, 2, *)
            Set context("ready") = ##class(isc.bytehunter.orphans.References).%New().Check(context("key"), location)
        }
    }
    If context("ready") '= "" {
        Set reason = context("ready")
        Quit 0
    }
    Set ref = context("ref")
    If '$data(@ref@(key)) {
        Set reason = "it is gone already"
        Quit 0
    }
    Set size = ..ObjectBytes(ref, key, $get(@ref@(key)))
    If size '= bytes {
        Set reason = "its size changed since the scan ("_bytes_" to "_size_" bytes): it is in use"
        Quit 0
    }
    If $data(^||bh.r("mark", context("key"), key)) {
        Set reason = "an object refers to it now"
        Quit 0
    }
    Quit 1
}

/// Export the streams' nodes to one file, see Analyzer:ExportNodes
ClassMethod ExportBatch(finding As isc.bytehunter.data.OrphanFinding, ByRef keys, file As %String, ByRef context) As %Status
{
    Set key = ""
    For {
        Set key = $order(keys(key))
        Quit:key=""
        Set nodes(key, 1) = $listbuild($name(@context("ref")@(key)), "", key)
    }
    Quit ..ExportNodes(.nodes, file)
}

/// Kill the stream's node, with its chunks
ClassMethod Delete(finding As isc.bytehunter.data.OrphanFinding, key As %String, ByRef context) As %Status
{
    Kill @context("ref")@(key)
    Quit $$$OK
}

ClassMethod RestoreBatch(deletion As isc.bytehunter.data.Deletion, ByRef keys, file As %String) As %Status
{
    Quit ..RestoreNodes(file, .keys)
}

/// The references read for the check
ClassMethod Finish(finding As isc.bytehunter.data.OrphanFinding, ByRef context)
{
    Kill ^||bh.r
}

}
