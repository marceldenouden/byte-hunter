/// Analyzer A: interoperability messages.
/// <ul>
/// <li><b>body-without-header:</b> message bodies no header points to. A purge with
/// BodiesToo = 0, the default of Ens.MessageHeader.Purge and the purge task, leaves them behind.
/// HL7 and other EDI batch documents count as referenced when any document of their batch is.</li>
/// <li><b>header-without-body:</b> headers whose body no longer exists. Little space, broken data.</li>
/// <li><b>process-without-session:</b> business process instances whose session has no headers left.</li>
/// </ul>
/// Mark: the headers of every interop namespace, keyed by the physical place of the body's extent
/// (database and data global), so a database several namespaces share is judged with all their headers.
/// With a namespace filter: the headers of the judged namespaces, and of the namespaces that resolve the data
/// global of one of their body extents to the same database (see Analyzer:Seeing). A header in any other
/// namespace cannot point to a body there.
/// Age: a body ID at or below the highest body ID of a header older than the minimum age, or at or
/// below its ID counter's value at the cutoff (data.CounterHistory), existed before the cutoff.
Class isc.bytehunter.orphans.Interop Extends isc.bytehunter.orphans.Analyzer
{

Parameter NAME = "interop";

Parameter DELETABLE = "body-without-header,header-without-body,process-without-session";

/// Objects per export when deleting
Parameter EXPORTBATCH = 1000;

/// An export is a folder: nodes.gof with the objects' nodes, and files/ with copies of the stream files they hold
/// (exports before 0.21.0 are a .gof file)
Parameter EXPORTEXTENSION;

/// Virtual documents that can be deleted: their class, and the global their segments are in ("" for EDI XML,
/// whose content is a stored XML DOM). The export holds their segments; a segment other documents still use
/// stays. DICOM documents ("dicom") keep their data sets in DICOMDATA and in files, see CheckDicom. Other virtual
/// documents are kept.
Parameter VDOCFAMILIES = "EnsLib.HL7.Message:^EnsHL7.Segment,EnsLib.EDI.X12.Document:^EnsEDI.X12.Segment,EnsLib.EDI.EDIFACT.Document:^EnsEDI.EDIFACT.Segment,EnsLib.EDI.ASTM.Document:^EnsEDI.ASTM.Segment,EnsLib.EDI.XML.Document:,EnsLib.DICOM.Document:dicom";

/// Where DICOM data sets keep their data, by Key (see the EnsDICOM include, DICOMData)
Parameter DICOMDATA = "^EnsDICOM.Data";

/// At most this many documents go with one (its batch, its copies)
Parameter MAXCASCADE = 10000;

/// Extents of message bodies, swept in every interop namespace that has them. Classes named by
/// headers are swept too, with medium confidence: they may also be used as plain tables.
Parameter BODYCLASSES = "Ens.MessageBody,Ens.StringContainer,Ens.StreamContainer,EnsLib.HL7.Message,EnsLib.EDI.X12.Document,EnsLib.EDI.XML.Document,EnsLib.EDI.EDIFACT.Document,EnsLib.EDI.ASTM.Document,EnsLib.DICOM.Document";

/// Rows between progress updates (and cancel checks)
Parameter BATCH = 100000;

Method Run() As %Status
{
    Set sc = $$$OK
    Try {
        Kill ^||bh.o
        Do ##class(isc.bytehunter.collect.Databases).Directories(, .names)
        Set judge = ..Namespaces(), cutoffUTC = ..CutoffUTC()

        // interop namespaces, and which header databases they have; a shared one is read once
        $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.all))
        Set ns = "", total = 0
        For {
            Set ns = $order(all(ns))
            Quit:ns=""
            If '##class(%EnsembleMgr).IsEnsembleNamespace(ns) {
                Continue
            }
            Set key = ..Key(ns, "^Ens.MessageHeaderD")
            Continue:key=""
            Set interop(ns) = key, total = total + 1
            Set:'$data(headerDb(key)) headerDb(key) = ns
        }

        // mark: the headers of every interop namespace, or with a namespace filter those of the judged
        // namespaces first, then those of the namespaces that see one of their body extents the same way
        Set done = 0, key = ""
        For {
            Set key = $order(headerDb(key), 1, ns)
            Quit:key=""
            If (judge'="") && '..SharesHeaders(.interop, key, judge) {
                Continue
            }
            Do ..Progress(done / total * 0.4, "Reading message headers in "_ns)
            Do ..MarkHeaders(ns, cutoffUTC)
            Set read(key) = "", done = done + 1
        }
        If judge '= "" {
            Set ns = ""
            For {
                Set ns = $order(interop(ns))
                Quit:ns=""
                Continue:(","_judge_",")'[(","_ns_",")
                Do ..KnownBodies(ns, ..#BODYCLASSES)
                Set loc = ""
                For {
                    Set loc = $order(^||bh.o("extent", ns, loc))
                    Quit:loc=""
                    Set ext = ..Key(ns, loc), db = $get(names($piece(ext, "|")))
                    If (db="") || ##class(isc.bytehunter.collect.Databases).IsSystem(db) {
                        Continue
                    }
                    If $data(@("^|"""_ns_"""|"_$extract(loc, 2, *)))<10 {
                        Continue
                    }
                    Set wanted(ext) = loc
                }
            }
            Set ns = ""
            For {
                Set ns = $order(interop(ns), 1, key)
                Quit:ns=""
                Set:$data(read(key)) skip(ns) = ""
            }
            Do ..Seeing(.wanted, .skip, .more)
            Do ..ShowRelated("message bodies", .more)
            Set ns = ""
            For {
                Set ns = $order(more(ns))
                Quit:ns=""
                Set key = $get(interop(ns))
                If (key="") || $data(read(key)) {
                    Continue
                }
                Set reader = headerDb(key)
                Do ..Progress(done / total * 0.4, "Reading message headers in "_reader)
                Do ..MarkHeaders(reader, cutoffUTC)
                Set read(key) = "", done = done + 1
            }
            // only the namespaces whose headers were read
            Set ns = ""
            For {
                Set ns = $order(interop(ns), 1, key)
                Quit:ns=""
                Kill:'$data(read(key)) interop(ns)
            }
        }
        // the body extents: of the classes headers name, and of the known body classes
        Set ns = ""
        For {
            Set ns = $order(interop(ns))
            Quit:ns=""
            Do ..KnownBodies(ns, ..#BODYCLASSES)
            Set loc = ""
            For {
                Set loc = $order(^||bh.o("extent", ns, loc), 1, info)
                Quit:loc=""
                Set ext = ..Key(ns, loc)
                Continue:ext=""
                Set:'$data(extents(ext)) extents(ext) = $listbuild(ns) _ info
                Set extents(ext, ns) = ""
                Merge ^||bh.o("mark", ext) = ^||bh.o("raw", ns, loc)
                Set old = $get(^||bh.o("oldmax", ns, loc))
                If (old'="") && (old>$get(oldmax(ext))) {
                    Set oldmax(ext) = old
                }
            }
        }
        Kill ^||bh.o("raw")

        // sweep the body extents in non-system databases that a judged namespace sees
        Set ext = "", count = 0
        For {
            Set ext = $order(extents(ext))
            Quit:ext=""
            Set count = count + 1
        }
        Set done = 0
        For {
            Set ext = $order(extents(ext), 1, info)
            Quit:ext=""
            Set done = done + 1
            Set db = $get(names($piece(ext, "|")))
            If (db="") || ##class(isc.bytehunter.collect.Databases).IsSystem(db) {
                Continue
            }
            Set ns = ..Judged(.extents, ext, judge)
            Continue:ns=""
            Do ..Progress(0.4 + (done / count * 0.5), "Checking "_$list(info, 4)_" in "_db)
            Do ..SweepExtent(ext, ns, db, info, $get(oldmax(ext)))
        }

        // headers without a body, business processes without headers
        Set key = ""
        For {
            Set key = $order(headerDb(key), 1, ns)
            Quit:key=""
            Set db = $get(names($piece(key, "|")))
            If (db="") || ##class(isc.bytehunter.collect.Databases).IsSystem(db) {
                Continue
            }
            If (judge'="") && ((","_judge_",")'[(","_ns_",")) {
                Continue
            }
            Do ..Progress(0.9, "Checking headers and business processes in "_ns)
            Do ..ReportHeaders(ns, db)
            Do ..CheckProcesses(ns, cutoffUTC)
            Do ..ReportProcesses(ns, db)
        }
        Do ..Progress(1, "Interoperability done")
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Kill ^||bh.o
    Quit sc
}

/// True when a judged namespace keeps its headers in the header database <var>key</var>
ClassMethod SharesHeaders(ByRef interop, key As %String, judge As %String) As %Boolean [ Private ]
{
    For i = 1:1:$length(judge, ",") {
        Set ns = $piece(judge, ",", i)
        Return:(ns'="")&&($get(interop(ns))=key) 1
    }
    Quit 0
}

/// The first judged namespace that sees extent <var>ext</var>, "" when none does
ClassMethod Judged(ByRef extents, ext As %String, judge As %String) As %String [ Private ]
{
    Set ns = ""
    For {
        Set ns = $order(extents(ext, ns))
        Quit:ns=""
        Return:(judge="")||((","_judge_",")[(","_ns_",")) ns
    }
    Quit ""
}

Method SweepExtent(ext As %String, ns As %String, db As %String, info As %List, oldmax As %String) [ Private ]
{
    // info: $lb(namespace, data location, id location, root class, known body class, sql table, has ParentId)
    Set loc = $list(info, 2), idLocation = $list(info, 3), root = $list(info, 4), known = $list(info, 5)
    Set fromCounter = ##class(isc.bytehunter.data.CounterHistory).ProvenBefore(db, idLocation, ..CutoffLocal())
    Set limit = $select(fromCounter>oldmax: fromCounter, 1: oldmax)
    // batch documents: a batch is referenced when any of its documents is
    Kill ^||bh.o("parent")
    Do:$list(info, 7) ..ReadParents(ns, $list(info, 6))
    Set child = ""
    For {
        Set child = $order(^||bh.o("parent", child))
        Quit:child=""
        Set top = ..Top(child)
        Set ^||bh.o("top", child) = top
        Set:$data(^||bh.o("mark", ext, child)) ^||bh.o("kepttop", top) = ""
    }

    // per concrete class: ^||bh.o("cand", class, id) = bytes, found(class) = $lb(orphans, unproven, bytes)
    Set ref = "^|""" _ ns _ """|" _ $extract(loc, 2, *)
    Set seen = 0, id = ""
    For {
        Set value = ""
        Set id = $order(@ref@(id), 1, value)
        Quit:id=""
        Set seen = seen + 1
        Do:(seen # ..#BATCH = 0) ..Progress(..Fraction(), "Checking "_root_" in "_db_": "_$fnumber(seen, ",")_" objects")
        If $data(^||bh.o("mark", ext, id)) || $data(^||bh.o("kepttop", id)) {
            Continue
        }
        If $data(^||bh.o("top", id), top) {
            If $data(^||bh.o("mark", ext, top)) || $data(^||bh.o("kepttop", top)) {
                Continue
            }
        }
        Set class = ..ConcreteClass(value, root)
        Set totals = $get(found(class), $listbuild(0, 0, 0))
        If (limit '= "") && (id ? 1.N) && (id <= limit) {
            Set bytes = ..ObjectBytes(ref, id, value)
            Set ^||bh.o("cand", class, id) = bytes
            Set $list(totals, 1) = $list(totals, 1) + 1, $list(totals, 3) = $list(totals, 3) + bytes
        } Else {
            Set $list(totals, 2) = $list(totals, 2) + 1
        }
        Set found(class) = totals
    }
    Kill ^||bh.o("parent"), ^||bh.o("top"), ^||bh.o("kepttop")

    Set proof = ..AgeProof(limit, oldmax, fromCounter, idLocation)
    Set notes = $select(known: root_" is a message body class.", 1: root_" is used as a message body by headers, but may also hold data that is not a message.")
        _ " Size: the objects' own data in "_loc_"; their index entries and the streams they point to are not included."
        _ " A body held only by a business process context, without a header, also counts; the minimum age rules out almost all of these."
        _ $select($list(info, 7): " Batch documents count as referenced when any document of their batch is.", 1: "")
        _ $select((","_..#VDOCFAMILIES)[(","_root_":"): " Their segments are not included either: segments can be shared between documents, and"
            _ " deleting a document frees a segment only when no other document uses it.", 1: "")
    Set class = ""
    For {
        Set class = $order(found(class), 1, totals)
        Quit:class=""
        Do ..AddFinding("body-without-header", ns, db, class, $list(totals, 1), $list(totals, 2), $list(totals, 3), 1,
            $select(known: "high", 1: "medium"), proof, notes, class)
    }
}

/// The class of an object in an extent: default storage puts "~Root~Sub~Class~" first in the data
/// node of subclass objects, and nothing for objects of the extent root itself
ClassMethod ConcreteClass(value As %String, root As %String) As %String [ Private ]
{
    Quit:'$listvalid(value) root
    Set names = $listget(value, 1)
    Quit:$extract(names)'="~" root
    Set class = $piece(names, "~", $length(names, "~") - 1)
    Quit $select(class="": root, 1: class)
}

/// Text for AgeProof
Method AgeProof(limit As %String, oldmax As %String, fromCounter As %String, idLocation As %String) As %String [ Private ]
{
    Set cutoff = ..CutoffLocal()
    Quit:limit="" "None: no header older than "_..MinAgeDays()_" days points into this extent, and the counter history of "_idLocation_" does not reach back to "_cutoff_" yet"
    Quit "IDs at or below "_limit_" existed before "_cutoff_": "
        _ $select(limit=oldmax: "highest body ID of a header created before then", 1: "value of "_idLocation_" then, from the counter history")
}

/// Fraction for progress updates while sweeping: within the sweep phase
Method Fraction() As %Numeric [ Private ]
{
    Quit (..Scanner.Scan.Progress - ..From) / $select(..To>..From: ..To - ..From, 1: 1)
}

/// Top of the batch of <var>id</var>, following ^||bh.o("parent")
ClassMethod Top(id As %String) As %String [ Private ]
{
    Set top = id
    For i = 1:1:50 {
        Quit:'$data(^||bh.o("parent", top), parent)
        Set top = parent
    }
    Quit top
}

Method ReportHeaders(ns As %String, db As %String) [ Private ]
{
    Set count = 0, unproven = 0, id = ""
    For {
        Set id = $order(^||bh.o("nobody", ns, id), 1, old)
        Quit:id=""
        If old {
            Set ^||bh.o("cand", "header", id) = "", count = count + 1
        } Else {
            Set unproven = unproven + 1
        }
    }
    Set perObject = ..BytesPerObject(ns, "Ens.MessageHeader")
    Do ..AddFinding("header-without-body", ns, db, "Ens.MessageHeader", count, unproven, $select(perObject="": "", 1: count * perObject \ 1), 0,
        "high", "Header created before "_..CutoffUTC()_" (UTC)", "Headers that point to a body that no longer exists. Little space, but broken data: the message viewer cannot show them.", "header")
}

Method ReportProcesses(ns As %String, db As %String) [ Private ]
{
    Set count = 0, unproven = 0, id = ""
    For {
        Set id = $order(^||bh.o("process", id), 1, old)
        Quit:id=""
        If old {
            Set ^||bh.o("cand", "process", id) = "", count = count + 1
        } Else {
            Set unproven = unproven + 1
        }
    }
    Kill ^||bh.o("process")
    Set perObject = ..BytesPerObject(ns, "Ens.BusinessProcess")
    Do ..AddFinding("process-without-session", ns, db, "Ens.BusinessProcess", count, unproven, $select(perObject="": "", 1: count * perObject \ 1), 0,
        "medium", "Business process created before "_..CutoffUTC()_" (UTC)",
        "Business process instances whose session has no message headers left. Their context and thread objects (Ens.BP.Context, Ens.BP.Thread) are not counted.", "process")
}

/// In <var>namespace</var>: ^||bh.o("raw", ns, location, bodyId), ^||bh.o("oldmax", ns, location) = highest
/// numeric body ID of a header created before <var>cutoffUTC</var>, ^||bh.o("extent", ns, location) =
/// extent info, ^||bh.o("session", ns, session), and ^||bh.o("nobody", ns, header) = created before the cutoff.
/// Runs in the analysed namespace: only this class's own methods and % classes.
ClassMethod MarkHeaders(namespace As %String, cutoffUTC As %TimeStamp) [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set rs = ..Exec("SELECT ID, MessageBodyClassName, MessageBodyId, SessionId, TimeCreated FROM Ens.MessageHeader")
    While ..Fetch(rs) {
        Set:rs.SessionId'="" ^||bh.o("session", namespace, rs.SessionId) = ""
        Set class = rs.MessageBodyClassName, body = rs.MessageBodyId
        If (class="") || (body="") {
            Continue
        }
        If '$data(classes(class), loc) {
            Set loc = ..Extent(namespace, class, 0), classes(class) = loc
        }
        Continue:loc=""
        Set old = (rs.TimeCreated '= "") && (rs.TimeCreated ']] cutoffUTC)
        Set ^||bh.o("raw", namespace, loc, body) = ""
        If '$data(@loc@(body)) {
            Set ^||bh.o("nobody", namespace, rs.ID) = old
            Continue
        }
        // only a body that exists proves its ID was handed out before the header
        If old && (body ? 1.N) && (body > $get(^||bh.o("oldmax", namespace, loc))) {
            Set ^||bh.o("oldmax", namespace, loc) = body
        }
    }
}

/// ^||bh.o("extent", ns, location) for the body classes in <var>classes</var> that <var>namespace</var> has
ClassMethod KnownBodies(namespace As %String, classes As %String) [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    For i = 1:1:$length(classes, ",") {
        Do ..Extent(namespace, $piece(classes, ",", i), 1)
    }
}

/// Data location of <var>class</var>'s extent, "" when it has none, and ^||bh.o("extent", ns, location) =
/// $lb(location, id location, root class, known body class, sql table, has ParentId).
/// Runs in the analysed namespace.
ClassMethod Extent(namespace As %String, class As %String, known As %Boolean) As %String [ Private ]
{
    Set storage = ##class(%Dictionary.CompiledStorage).%OpenId(class_"||Default")
    Quit:'$isobject(storage) ""
    Set loc = storage.DataLocation
    Quit:$extract(loc)'="^" ""
    If $data(^||bh.o("extent", namespace, loc), info) {
        If known && '$list(info, 4) {
            Set $list(info, 4) = 1, ^||bh.o("extent", namespace, loc) = info
        }
        Quit loc
    }
    // the extent root: the class nearest the top whose storage has the same data location
    Set compiled = ##class(%Dictionary.CompiledClass).%OpenId(class), root = class
    If $isobject(compiled) {
        Set supers = compiled.PrimarySuper
        For i = 2:1:$length(supers, "~") {
            Set super = $piece(supers, "~", i)
            If (super="") || ($extract(super)="%") {
                Continue
            }
            Set other = ##class(%Dictionary.CompiledStorage).%OpenId(super_"||Default")
            If $isobject(other) && (other.DataLocation=loc) {
                Set root = super
            }
        }
    }
    Set rootClass = ##class(%Dictionary.CompiledClass).%OpenId(root)
    Set table = $select($isobject(rootClass): rootClass.SqlSchemaName_"."_rootClass.SqlTableName, 1: "")
    Set hasParent = ##class(%Dictionary.CompiledProperty).%ExistsId(root_"||ParentId")
    Set ^||bh.o("extent", namespace, loc) = $listbuild(loc, $select(storage.IdLocation'="": storage.IdLocation, 1: loc), root, known, table, hasParent)
    Quit loc
}

/// ^||bh.o("parent", id) = parent id for the batch documents of <var>table</var> (ParentId is "id:segment")
ClassMethod ReadParents(namespace As %String, table As %String) [ Private ]
{
    Quit:table=""
    New $Namespace
    Set $Namespace = namespace
    Set rs = ..Exec("SELECT ID, ParentId FROM "_table_" WHERE ParentId IS NOT NULL")
    While ..Fetch(rs) {
        Set parent = $piece(rs.ParentId, ":")
        Set:parent'="" ^||bh.o("parent", rs.ID) = parent
    }
}

/// ^||bh.o("process", id) = created before the cutoff, for the business processes whose session has no headers
ClassMethod CheckProcesses(namespace As %String, cutoffUTC As %TimeStamp) [ Private ]
{
    Kill ^||bh.o("process")
    New $Namespace
    Set $Namespace = namespace
    Set rs = ..Exec("SELECT ID, %SessionId AS SessionId, %TimeCreated AS TimeCreated FROM Ens.BusinessProcess")
    While ..Fetch(rs) {
        Continue:(rs.SessionId="")||$data(^||bh.o("session", namespace, rs.SessionId))
        Set ^||bh.o("process", rs.ID) = (rs.TimeCreated '= "") && (rs.TimeCreated ']] cutoffUTC)
    }
}

/// The VDOCFAMILIES entry "class:segment global" <var>class</var> belongs to, "" for none. Runs in the
/// analysed namespace (or where the class is known).
ClassMethod Family(class As %String) As %String [ Private ]
{
    Set list = ..#VDOCFAMILIES
    For i = 1:1:$length(list, ",") {
        Set entry = $piece(list, ",", i)
        Return:$classmethod(class, "%Extends", $piece(entry, ":")) entry
    }
    Quit ""
}

/// Deleting (see orphans.Cleaner): other virtual documents than those in VDOCFAMILIES, and
/// bodies of classes with ENSPURGE = 0, are kept, as the interoperability purge keeps the last
ClassMethod Refuse(finding As isc.bytehunter.data.OrphanFinding) As %String
{
    Quit:finding.Kind'="body-without-header" ""
    Quit ..BodyRefusal(finding.Namespace, finding.Target)
}

/// Why the bodies of <var>class</var> are not deleted, "" when they can be. Runs in the analysed namespace.
ClassMethod BodyRefusal(namespace As %String, class As %String) As %String [ Private ]
{
    New $Namespace
    Try {
        Set $Namespace = namespace
    } Catch {
        Return "namespace "_namespace_" is not available"
    }
    If '##class(%Dictionary.CompiledClass).%ExistsId(class) {
        Quit "class "_class_" does not exist (any more)"
    }
    If $classmethod(class, "%Extends", "Ens.VDoc.Interface") && (..Family(class)="") {
        Quit "Virtual documents of "_class_" cannot be deleted yet"
    }
    Quit:$parameter(class, "ENSPURGE")=0 "ENSPURGE is 0 for "_class_": the interoperability purge keeps its objects"
    Quit ""
}

/// Check one candidate again, as the scan did, and find what deleting it removes: a body still exists, is
/// still of its class, and no header in a namespace that sees its extent points to it now; a header still
/// has no body; a business process's session still has no headers. Then its nodes: its own, the global
/// streams it holds (also in serial objects and collections), and for a BPL process its context and threads.
/// An object holding a file stream is kept: deleting it would delete the file.
ClassMethod Verify(finding As isc.bytehunter.data.OrphanFinding, key As %String, bytes As %String, ByRef context, Output reason As %String) As %Boolean
{
    Set reason = "", ns = finding.Namespace, kind = finding.Kind
    Set:'$data(context("ready")) context("ready") = ..Prepare(finding, .context)
    If context("ready") '= "" {
        Set reason = context("ready")
        Quit 0
    }
    If kind = "body-without-header" {
        Set reason = ..CheckBody(ns, finding.Target, key, .context)
        Set h = ""
        For {
            Quit:reason'=""
            Set h = $order(context("headers", h))
            Quit:h=""
            Set found = ..HeadersOf(h, key, .context), ptr = 0
            While $listnext(found, ptr, header) {
                If ..Key(h, $list(header, 2)) = context("ext") {
                    Set reason = "header "_$list(header, 1)_" in "_h_" points to it"
                    Quit
                }
            }
        }
    } ElseIf kind = "header-without-body" {
        Set reason = ..CheckHeader(ns, key)
    } Else {
        Set reason = ..CheckProcess(ns, key)
    }
    Quit:reason'="" 0
    // a DICOM document: its data sets and files, which other documents may share
    If (kind = "body-without-header") && ($piece($get(context("family")), ":", 2) = "dicom") {
        Set reason = ..CheckDicom(finding, key, .nodes)
        Quit:reason'="" 0
        Set context("owned", key) = nodes
        Quit 1
    }
    // a virtual document: what goes with it, and its segments
    If (kind = "body-without-header") && ($get(context("family")) '= "") {
        Set reason = ..CheckDocument(finding, key, .context, .nodes)
        Quit:reason'="" 0
        Set context("owned", key) = nodes
        Quit 1
    }
    Set reason = ..Owned(ns, kind, finding.Target, key, .nodes)
    Quit:reason'="" 0
    Set context("owned", key) = nodes
    Quit 1
}

/// A virtual document (see VDOCFAMILIES): everything its %OnDelete deletes with it (documents copied from it,
/// its batch children, its batch parent when it was handled individually and the only child) must be orphans
/// of the same finding, and no document of its batch may have a header now. Its nodes: its own and those of
/// the documents that go with it, each with its segments (or XML DOM) as shared nodes. Returns why not, ""
/// when it may go.
ClassMethod CheckDocument(finding As isc.bytehunter.data.OrphanFinding, id As %String, ByRef context, Output nodes As %List) As %String [ Private ]
{
    Set ns = finding.Namespace, nodes = ""
    Set why = ..Cascade(ns, id, .context, .members, .batch)
    Quit:why'="" why
    // headers since the scan: for any document of its batch
    Set doc = ""
    For {
        Set doc = $order(batch(doc))
        Quit:doc=""
        Continue:doc=id
        Set h = ""
        For {
            Set h = $order(context("headers", h))
            Quit:h=""
            Set found = ..HeadersOf(h, doc, .context), ptr = 0
            While $listnext(found, ptr, header) {
                If ..Key(h, $list(header, 2))=context("ext") {
                    Return "document "_doc_" of its batch has a header now (header "_$list(header, 1)_" in "_h_")"
                }
            }
        }
    }
    // what goes with it must be orphans of this finding
    Set candidates = ##class(isc.bytehunter.data.OrphanScan).#CANDIDATES, scan = finding.Scan.%Id(), others = "", doc = ""
    For {
        Set doc = $order(members(doc))
        Quit:doc=""
        Continue:doc=id
        If '$data(@candidates@(scan, finding.%Id(), doc)) {
            Return "deleting it would also delete document "_doc_", which is not an orphan of this finding"
        }
        Set others = others _ $listbuild(doc)
    }
    Set doc = ""
    For {
        Set doc = $order(members(doc))
        Quit:doc=""
        Set why = ..DocumentNodes(ns, finding.Target, doc, .context, .nodes)
        Quit:why'=""
    }
    Quit:why'="" why
    Set context("with", id) = others
    Quit ""
}

/// A DICOM document: what its %OnDelete deletes (its FixedDataSet with its file, its PixelData file, the data of its
/// CommandSet and MutableDataSet in DICOMDATA) may be shared with other documents (a shallow clone shares all of it);
/// each of those must be an orphan of the same finding. Its nodes: its own, the FixedDataSet's, the two data nodes, and
/// the files (see Object). Returns why not, "" when it may go.
ClassMethod CheckDicom(finding As isc.bytehunter.data.OrphanFinding, id As %String, Output nodes As %List) As %String [ Private ]
{
    Set candidates = ##class(isc.bytehunter.data.OrphanScan).#CANDIDATES
    Set why = ..DicomParts(finding.Namespace, finding.Target, id, .nodes, .sharers)
    Quit:why'="" why
    Set doc = ""
    For {
        Set doc = $order(sharers(doc), 1, what)
        Quit:doc=""
        If '$data(@candidates@(finding.Scan.%Id(), finding.%Id(), doc)) {
            Return "it shares its "_what_" with document "_doc_", which is not an orphan of this finding: deleting it would break that one"
        }
    }
    Quit ""
}

/// The nodes of DICOM document <var>id</var>, and sharers(doc) = what another document shares with it.
/// Runs in the analysed namespace.
ClassMethod DicomParts(namespace As %String, class As %String, id As %String, Output nodes As %List, Output sharers) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Kill sharers
    Set nodes = "", ^||bh.missingfiles = 1
    Set why = ..Object(class, id, .nodes)
    Kill ^||bh.missingfiles
    Quit:why'="" why
    Set rs = ..Exec("SELECT FixedDataSet, MutableDataSet_AsLocal AS MutableLocal, MutableDataSet__Key AS MutableKey,"
        _ " CommandSet_AsLocal AS CommandLocal, CommandSet__Key AS CommandKey FROM EnsLib_DICOM.Document WHERE ID = ?", id)
    Quit:'..Fetch(rs) "it is gone already"
    Set fixed = rs.FixedDataSet, data = ..#DICOMDATA, keys = ""
    If 'rs.MutableLocal && (rs.MutableKey '= "") {
        Set keys = keys _ $listbuild($listbuild("MutableDataSet", rs.MutableKey))
    }
    If 'rs.CommandLocal && (rs.CommandKey '= "") {
        Set keys = keys _ $listbuild($listbuild("CommandSet", rs.CommandKey))
    }
    If (fixed '= "") && $classmethod("EnsLib.DICOM.FixedDataSet", "%ExistsId", fixed) {
        Set ^||bh.missingfiles = 1
        Set why = ..Object("EnsLib.DICOM.FixedDataSet", fixed, .nodes)
        Kill ^||bh.missingfiles
        Quit:why'="" why
        Set rs = ..Exec("SELECT ID FROM EnsLib_DICOM.Document WHERE FixedDataSet = ? AND ID <> ?", fixed, id)
        While ..Fetch(rs) {
            Set sharers(rs.ID) = "data set (FixedDataSet "_fixed_")"
        }
    }
    Set ptr = 0
    While $listnext(keys, ptr, entry) {
        Set part = $list(entry, 1), key = $list(entry, 2)
        If $data(@data@(key)) {
            Set nodes = nodes _ $listbuild($listbuild(data, key, ""))
        }
        Set rs = ..Exec("SELECT ID FROM EnsLib_DICOM.Document WHERE (MutableDataSet__Key = ? OR CommandSet__Key = ?) AND ID <> ?", key, key, id)
        While ..Fetch(rs) {
            Set:'$data(sharers(rs.ID)) sharers(rs.ID) = part_" data (key "_key_")"
        }
    }
    Quit ""
}

/// members(id) for what %OnDelete of document <var>id</var> deletes with it, itself included, and batch(id) for
/// every document of its batch (its top and all below it). Follows the columns the document type has (see
/// context("columns")). Runs in the analysed namespace.
ClassMethod Cascade(namespace As %String, id As %String, ByRef context, Output members, Output batch) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Kill members, batch
    Set table = context("table"), columns = context("columns")
    Set members(id) = "", todo(id) = "", count = 1
    For {
        Set doc = $order(todo(""))
        Quit:doc=""
        Kill todo(doc)
        Kill found
        If columns [ ",OriginalDocId," {
            Set rs = ..Exec("SELECT ID FROM "_table_" WHERE OriginalDocId = ?", doc)
            While ..Fetch(rs) { Set found(rs.ID) = "" }
        }
        If columns [ ",ParentId," {
            Set rs = ..Exec("SELECT ID FROM "_table_" WHERE ParentId = ? OR ParentId %STARTSWITH ?", doc, doc_":")
            While ..Fetch(rs) { Set found(rs.ID) = "" }
        }
        If (columns [ ",HandledIndividually,") && (columns [ ",ChildCount,") {
            Set rs = ..Exec("SELECT ParentId, HandledIndividually FROM "_table_" WHERE ID = ?", doc)
            If ..Fetch(rs) && rs.HandledIndividually && (rs.ParentId '= "") {
                Set parent = $piece(rs.ParentId, ":")
                Set rs = ..Exec("SELECT ChildCount FROM "_table_" WHERE ID = ?", parent)
                If ..Fetch(rs) && (rs.ChildCount=1) {
                    Set found(parent) = ""
                }
            }
        }
        Set new = ""
        For {
            Set new = $order(found(new))
            Quit:new=""
            Continue:$data(members(new))
            Set members(new) = "", todo(new) = "", count = count + 1
        }
        Return:count>..#MAXCASCADE "more than "_..#MAXCASCADE_" documents would be deleted with it"
    }
    // its batch: the top, and everything below it
    Set top = id
    If columns [ ",ParentId," {
        For i = 1:1:50 {
            Set rs = ..Exec("SELECT ParentId FROM "_table_" WHERE ID = ?", top)
            If '..Fetch(rs) || (rs.ParentId="") {
                Quit
            }
            Set top = $piece(rs.ParentId, ":")
        }
    }
    Set batch(top) = "", todo(top) = "", count = 1
    For {
        Set doc = $order(todo(""))
        If (doc="") || (columns'[",ParentId,") {
            Quit
        }
        Kill todo(doc)
        Set rs = ..Exec("SELECT ID FROM "_table_" WHERE ParentId = ? OR ParentId %STARTSWITH ?", doc, doc_":")
        While ..Fetch(rs) {
            Continue:$data(batch(rs.ID))
            Set batch(rs.ID) = "", todo(rs.ID) = "", count = count + 1
        }
        Return:count>..#MAXCASCADE "its batch has more than "_..#MAXCASCADE_" documents"
    }
    Quit ""
}

/// Add the nodes of document <var>id</var>: its own (see Object) and its segments as shared nodes,
/// $lb(segment global, segment ID, "", "segment", id), or for EDI XML its stored DOM, $lb(DOM reference, "", "",
/// "dom", id). Runs in the analysed namespace.
ClassMethod DocumentNodes(namespace As %String, class As %String, id As %String, ByRef context, ByRef nodes As %List) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set loc = context("loc"), concrete = ..ConcreteClass($get(@loc@(id)), context("root"))
    Set why = ..Object(concrete, id, .nodes)
    Quit:why'="" why
    Set segments = $piece(context("family"), ":", 2)
    If segments '= "" {
        For i = 1:1:+$get(@loc@(id, "segs")) {
            Set segment = $get(@loc@(id, "segs", i))
            Set:segment'="" nodes = nodes _ $listbuild($listbuild(segments, segment, "", "segment", id))
        }
        Quit ""
    }
    Set rs = ..Exec("SELECT %storedContentRef AS Ref FROM EnsLib_EDI_XML.Document WHERE ID = ?", id)
    If ..Fetch(rs) && (rs.Ref'="") {
        Set nodes = nodes _ $listbuild($listbuild(rs.Ref, "", "", "dom", id))
    }
    Quit ""
}

/// What all candidates of a finding share: the body extent and the namespaces whose headers to check (one
/// per header database). Returns why nothing can be checked, "" when it can.
ClassMethod Prepare(finding As isc.bytehunter.data.OrphanFinding, ByRef context) As %String [ Private ]
{
    Set ns = finding.Namespace
    // the stream properties per class, see Streams: read again for each deletion
    Kill ^||bh.props
    $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.all))
    Quit:'$data(all(ns)) "namespace "_ns_" no longer exists"
    Quit:'##class(%EnsembleMgr).IsEnsembleNamespace(ns) "namespace "_ns_" no longer has interoperability"
    // headers and processes: their finding is per header database
    If finding.Kind '= "body-without-header" {
        Set headers = ..Key(ns, "^Ens.MessageHeaderD")
        Quit $select(headers="": "the message headers of "_ns_" are not in a local database", 1: ..Moved(finding, $piece(headers, "|")))
    }
    Set info = ..ExtentInfo(ns, finding.Target)
    Quit:info="" "class "_finding.Target_" has no extent in "_ns
    Set loc = $list(info, 1), context("loc") = loc, context("root") = $list(info, 3), context("ext") = ..Key(ns, loc)
    Set context("table") = $list(info, 5), context("family") = ..FamilyIn(ns, finding.Target), context("columns") = ..ColumnsIn(ns, $list(info, 3))
    Quit:context("ext")="" "the data of "_finding.Target_" is not in a local database"
    Set moved = ..Moved(finding, $piece(context("ext"), "|"))
    Quit:moved'="" moved
    Set wanted(context("ext")) = loc
    Do ..Seeing(.wanted, .none, .seeing)
    Set seeing(ns) = "", n = ""
    For {
        Set n = $order(seeing(n))
        Quit:n=""
        If '##class(%EnsembleMgr).IsEnsembleNamespace(n) {
            Continue
        }
        Set headers = ..Key(n, "^Ens.MessageHeaderD")
        If (headers="") || $data(headerDb(headers)) {
            Continue
        }
        Set headerDb(headers) = "", context("headers", n) = ""
    }
    Quit ""
}

/// Family for a class of the analysed namespace
ClassMethod FamilyIn(namespace As %String, class As %String) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Quit ..Family(class)
}

/// ",column,..." for the batch columns <var>class</var> has (see Cascade). Runs in the analysed namespace.
ClassMethod ColumnsIn(namespace As %String, class As %String) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set columns = ","
    For column = "OriginalDocId", "ParentId", "HandledIndividually", "ChildCount" {
        If ##class(%Dictionary.CompiledProperty).%ExistsId(class_"||"_column) {
            Set columns = columns _ column _ ","
        }
    }
    Quit columns
}

/// The extent info of <var>class</var> (see Extent), "" when it has none. Runs in the analysed namespace.
ClassMethod ExtentInfo(namespace As %String, class As %String) As %List [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Kill ^||bh.o("extent", namespace)
    Set loc = ..Extent(namespace, class, 0)
    Set info = $select(loc="": "", 1: $get(^||bh.o("extent", namespace, loc)))
    Kill ^||bh.o("extent", namespace)
    Quit info
}

/// Why body <var>id</var> no longer counts, "" when it does. Runs in the analysed namespace.
ClassMethod CheckBody(namespace As %String, class As %String, id As %String, ByRef context) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set loc = context("loc")
    Quit:'$data(@loc@(id)) "it is gone already"
    Set concrete = ..ConcreteClass($get(@loc@(id)), context("root"))
    Quit:concrete'=class "it is an object of "_concrete_" now"
    Quit ""
}

/// The headers in <var>namespace</var> whose body ID is <var>id</var>: a list of $lb(header, data location
/// of the body class). Runs in the analysed namespace.
ClassMethod HeadersOf(namespace As %String, id As %String, ByRef context) As %List [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    If '$data(context("statement", namespace), statement) {
        Set statement = ##class(%SQL.Statement).%New()
        $$$ThrowOnError(statement.%Prepare("SELECT ID, MessageBodyClassName FROM Ens.MessageHeader WHERE MessageBodyId = ?", 0))
        Set context("statement", namespace) = statement
    }
    Set rs = statement.%Execute(id)
    $$$ThrowOnError($select(rs.%SQLCODE<0: $$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message), 1: $$$OK))
    Set found = ""
    While ..Fetch(rs) {
        Set class = rs.MessageBodyClassName
        // as the purge does: no class and a numeric ID is an Ens.MessageBody
        If (class="") && (id=+id) {
            Set class = "Ens.MessageBody"
        }
        Continue:class=""
        If '$data(context("location", namespace, class), loc) {
            Set storage = ##class(%Dictionary.CompiledStorage).%OpenId(class_"||Default")
            Set loc = $select($isobject(storage): storage.DataLocation, 1: ""), context("location", namespace, class) = loc
        }
        Set:loc'="" found = found _ $listbuild($listbuild(rs.ID, loc))
    }
    Quit found
}

/// Why header <var>id</var> no longer counts, "" when it does. Runs in the analysed namespace.
ClassMethod CheckHeader(namespace As %String, id As %String) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set rs = ..Exec("SELECT MessageBodyClassName, MessageBodyId FROM Ens.MessageHeader WHERE ID = ?", id)
    Quit:'..Fetch(rs) "it is gone already"
    Set class = rs.MessageBodyClassName, body = rs.MessageBodyId
    Quit:(class="")||(body="") "it has no body to miss"
    Set storage = ##class(%Dictionary.CompiledStorage).%OpenId(class_"||Default")
    Quit:'$isobject(storage) "the class of its body, "_class_", has no storage"
    Set loc = storage.DataLocation
    Quit:$data(@loc@(body)) "its body "_body_" exists again"
    Quit ""
}

/// Why business process <var>id</var> no longer counts, "" when it does. Runs in the analysed namespace.
ClassMethod CheckProcess(namespace As %String, id As %String) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set rs = ..Exec("SELECT %SessionId AS SessionId FROM Ens.BusinessProcess WHERE ID = ?", id)
    Quit:'..Fetch(rs) "it is gone already"
    Set session = rs.SessionId
    Quit:session="" "it has no session"
    Set rs = ..Exec("SELECT TOP 1 ID FROM Ens.MessageHeader WHERE SessionId = ?", session)
    Quit:..Fetch(rs) "its session "_session_" has message headers again"
    Quit ""
}

/// The nodes deleting a candidate removes: <var>nodes</var> is a list of $lb(location, id, class), class ""
/// for a stream. The first is the object itself. Returns why it cannot go, "" when it can.
/// Runs in the analysed namespace.
ClassMethod Owned(namespace As %String, kind As %String, target As %String, id As %String, Output nodes As %List) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set nodes = ""
    Quit:kind="body-without-header" ..Object(target, id, .nodes)
    Quit:kind="header-without-body" ..Object("Ens.MessageHeader", id, .nodes)
    Set why = ..Object("Ens.BusinessProcess", id, .nodes)
    Quit:why'="" why
    // a BPL process deletes its context and threads with it
    Set rs = ..Exec("SELECT %Context AS Context FROM Ens.BusinessProcessBPL WHERE ID = ?", id)
    If ..Fetch(rs) && (rs.Context '= "") {
        Set why = ..Object("Ens.BP.Context", rs.Context, .nodes)
        Quit:why'="" why
    }
    Set rs = ..Exec("SELECT ID FROM Ens_BP.Thread WHERE %Process = ?", id)
    While ..Fetch(rs) {
        Set why = ..Object("Ens.BP.Thread", rs.ID, .nodes)
        Quit:why'=""
    }
    Quit why
}

/// Add the nodes of one object, see Owned
ClassMethod Object(class As %String, id As %String, ByRef nodes As %List) As %String [ Private ]
{
    Set object = $classmethod(class, "%OpenId", id, 0, .sc)
    Quit:'$isobject(object) class_" "_id_" cannot be opened: "_$system.Status.GetOneErrorText(sc)
    Set concrete = object.%ClassName(1)
    Set storage = ##class(%Dictionary.CompiledStorage).%OpenId(concrete_"||Default")
    Quit:'$isobject(storage) concrete_" has no default storage"
    Set nodes = nodes _ $listbuild($listbuild(storage.DataLocation, id, concrete))
    Quit ..Streams(object, .nodes, 0)
}

/// Add the global streams <var>object</var> holds, in its own properties, its serial objects and its
/// collections
ClassMethod Streams(object As %RegisteredObject, ByRef nodes As %List, depth As %Integer) As %String [ Private ]
{
    Quit:depth>10 ""
    Set class = object.%ClassName(1)
    // the stream and serial properties of each class, once per process
    If '$data(^||bh.props(class)) {
        Set rs = ..Exec("SELECT p.Name, p.Collection, c.ClassType FROM %Dictionary.CompiledProperty p"
            _ " JOIN %Dictionary.CompiledClass c ON c.ID = p.Type WHERE p.parent = ? AND p.Storable = 1 AND c.ClassType IN ('stream', 'serial')", class)
        Set list = ""
        While ..Fetch(rs) {
            Set list = list _ $listbuild($listbuild(rs.Name, rs.Collection, rs.ClassType))
        }
        Set ^||bh.props(class) = list
    }
    Set list = ^||bh.props(class), ptr = 0, why = ""
    While $listnext(list, ptr, property) {
        Set name = $list(property, 1), stream = ($list(property, 3) = "stream")
        Set value = $property(object, name)
        Continue:'$isobject(value)
        If $list(property, 2) = "" {
            Set why = $select(stream: ..Stream(value, .nodes), 1: ..Streams(value, .nodes, depth + 1))
            Quit:why'=""
            Continue
        }
        Set k = ""
        For {
            Set element = value.GetNext(.k)
            Quit:k=""
            Continue:'$isobject(element)
            Set why = $select(stream: ..Stream(element, .nodes), 1: ..Streams(element, .nodes, depth + 1))
            Quit:why'=""
        }
        Quit:why'=""
    }
    Quit why
}

/// Add one stream; a file stream or another kind with data cannot be exported
ClassMethod Stream(stream As %Stream.Object, ByRef nodes As %List) As %String [ Private ]
{
    Quit:stream.IsNull() ""
    If stream.%Extends("%Stream.GlobalCharacter") || stream.%Extends("%Stream.GlobalBinary") {
        If (stream.Id'="") && (stream.%Location'="") {
            Set nodes = nodes _ $listbuild($listbuild(stream.%Location, stream.Id, ""))
        }
        Quit ""
    }
    // a file stream: deleting the object deletes the file, so the export holds a copy
    If stream.%Extends("%Stream.FileBinary") || stream.%Extends("%Stream.FileCharacter") || stream.%Extends("%Library.FileStreamAdaptor") {
        Set path = stream.Filename
        Quit:path="" ""
        // a DICOM document's %OnDelete clears its stale file pointers itself (a shallow clone's deleted original)
        If '##class(%File).Exists(path) {
            Quit $select($get(^||bh.missingfiles): "", 1: "its file stream "_path_" does not exist")
        }
        Set nodes = nodes _ $listbuild($listbuild(path, "", "", "file"))
        Quit ""
    }
    Quit "it holds a stream of class "_stream.%ClassName(1)_", which cannot be exported yet"
}

/// Export the nodes of the candidates (see Owned) to the folder <var>file</var>: nodes.gof (see
/// Analyzer:ExportNodes) and copies of their stream files in files/
ClassMethod ExportBatch(finding As isc.bytehunter.data.OrphanFinding, ByRef keys, file As %String, ByRef context) As %Status
{
    // absolute paths: NormalizeDirectory with a base gives "" while the base does not exist yet
    Set folder = ##class(%File).NormalizeDirectory(file), copies = ##class(%File).NormalizeDirectory(folder_"files"), copied = 0
    Quit:'##class(%File).CreateDirectoryChain(folder) $$$ERROR($$$GeneralError, "Cannot create the export folder "_folder)
    Set ns = finding.Namespace, key = ""
    For {
        Set key = $order(keys(key))
        Quit:key=""
        Set list = $get(context("owned", key)), ptr = 0, n = 0
        Kill shared
        While $listnext(list, ptr, node) {
            Set kind = $listget(node, 4)
            If kind = "file" {
                Set path = $list(node, 1), copied = copied + 1
                Set name = copied _ "-" _ ##class(%File).GetFilename(path), to = copies _ name
                If (copied=1) && '##class(%File).CreateDirectoryChain(copies) {
                    Return $$$ERROR($$$GeneralError, "Cannot create "_copies)
                }
                If '##class(%File).CopyFile(path, to, 0, .rc) {
                    Return $$$ERROR($$$GeneralError, "Cannot copy "_path_" to "_to_" (error "_$get(rc)_")")
                }
                If ##class(%File).GetFileSize(to)'=##class(%File).GetFileSize(path) {
                    Return $$$ERROR($$$GeneralError, "The copy of "_path_" is incomplete")
                }
                Set n = n + 1, nodes(key, n) = $listbuild(path, "", "", "file", name)
                Continue
            }
            If kind = "" {
                Set ref = ..Reference(ns, $list(node, 1), $list(node, 2))
                Return:ref="" $$$ERROR($$$GeneralError, "The node "_$list(node, 1)_"("_$list(node, 2)_") is not in a local database")
                Set n = n + 1, nodes(key, n) = $listbuild(ref, $list(node, 3), $list(node, 2))
                Continue
            }
            // a segment or XML DOM: once per candidate, with every document of it that uses it
            Set ref = $select(kind="segment": ..SegmentReference(ns, $list(node, 1), $list(node, 2)), 1: ..Extended(ns, $list(node, 1)))
            Return:ref="" $$$ERROR($$$GeneralError, "The "_kind_" "_$list(node, 1)_" "_$list(node, 2)_" is not in a local database")
            If '$data(shared(ref), m) {
                Set n = n + 1, m = n, shared(ref) = m
                Set nodes(key, m) = $listbuild(ref, "", "", "shared", "", $select(kind="segment": $listbuild(0), 1: $listbuild("U", "refs")))
            }
            Set $list(nodes(key, m), 5) = $list(nodes(key, m), 5) _ $listbuild($list(node, 5))
        }
    }
    Quit ..ExportNodes(.nodes, ##class(%File).NormalizeFilename("nodes.gof", folder))
}

/// Extended reference to a segment: an ID "a,b" is two subscripts, otherwise one
ClassMethod SegmentReference(namespace As %String, global As %String, segment As %String) As %String [ Private ]
{
    Set ref = ..Extended(namespace, global)
    Quit:ref="" ""
    Quit:segment["," $name(@ref@($piece(segment, ","), $piece(segment, ",", 2)))
    Quit $name(@ref@(segment))
}

/// <var>reference</var> (a global with subscripts, as <var>namespace</var> sees it) by database directory;
/// "" when it is not in a local database
ClassMethod Extended(namespace As %String, reference As %String) As %String [ Private ]
{
    Set global = $qsubscript(reference, 0)
    Set dir = ##class(isc.bytehunter.collect.Namespaces).Resolve(namespace, $extract(global, 2, *))
    Quit:dir="" ""
    Set ref = "^|""^^" _ dir _ """|" _ $extract(global, 2, *)
    For i = 1:1:$qlength(reference) {
        Set ref = $name(@ref@($qsubscript(reference, i)))
    }
    Quit ref
}

/// Extended reference, by database directory, to node <var>id</var> of <var>location</var> as
/// <var>namespace</var> sees it; "" when it is not in a local database
ClassMethod Reference(namespace As %String, location As %String, id As %String) As %String [ Private ]
{
    Set dir = ##class(isc.bytehunter.collect.Namespaces).Resolve(namespace, ##class(isc.bytehunter.collect.Classes).GlobalName(location))
    Quit:dir="" ""
    Set base = "^|""^^" _ dir _ """|" _ $extract(location, 2, *)
    Quit $name(@base@(id))
}

/// Delete one candidate as the interoperability purge does: %DeleteId on its class (a BPL process deletes
/// its context and threads), and for a body its search table entries
ClassMethod Delete(finding As isc.bytehunter.data.OrphanFinding, key As %String, ByRef context) As %Status
{
    Set nodes = $get(context("owned", key)), class = ""
    Set:nodes'="" class = $list($list(nodes, 1), 3)
    Kill context("owned", key)
    // the documents of its batch that %OnDelete deletes with it
    Set:$get(context("with", key))'="" context("deleted with", key) = context("with", key)
    Kill context("with", key)
    Set:class="" class = $case(finding.Kind, "body-without-header": finding.Target, "header-without-body": "Ens.MessageHeader", : "Ens.BusinessProcess")
    Quit ..DeleteObject(finding.Namespace, class, key, finding.Kind = "body-without-header")
}

/// Runs in the analysed namespace
ClassMethod DeleteObject(namespace As %String, class As %String, id As %String, body As %Boolean) As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set sc = $classmethod(class, "%DeleteId", id)
    Quit:$$$ISERR(sc) sc
    // the purge carries on when this fails, and so do we
    Do:body $classmethod("Ens.SearchTableBase", "RemoveSearchTableEntries", class, id, 1)
    Quit $$$OK
}

/// Put the nodes of the candidates back from their export, then rebuild the objects' indexes. A node or file
/// that exists again is left alone; it counts as restored when it is the same as in the export.
ClassMethod RestoreBatch(deletion As isc.bytehunter.data.Deletion, ByRef keys, file As %String) As %Status
{
    // a folder since 0.21.0, a .gof file before
    Set folder = $select(##class(%File).DirectoryExists(file): ##class(%File).NormalizeDirectory(file), 1: "")
    Set sc = ..RestoreNodes($select(folder'="": ##class(%File).NormalizeFilename("nodes.gof", folder), 1: file), .keys, .rebuild, .files)
    // the stream files, back where their streams point; a file that exists again is left alone
    Set key = ""
    For {
        Set key = $order(files(key))
        Quit:key=""
        Set n = ""
        For {
            Set n = $order(files(key, n), 1, info)
            Quit:n=""
            Set path = $list(info, 1), copy = ##class(%File).NormalizeDirectory(folder_"files") _ $list(info, 5)
            // a file two documents of this export share (a DICOM shallow clone): once
            Continue:$data(copiedBack(path))
            If ##class(%File).Exists(path) {
                // the same as its copy: put back by a restore that stopped half way, tried again
                If '..SameFile(path, copy) {
                    Set sc = $system.Status.AppendStatus(sc, $$$ERROR($$$GeneralError, path_" exists again: not restored"))
                }
                Set copiedBack(path) = ""
                Continue
            }
            Do ##class(%File).CreateDirectoryChain(##class(%File).GetDirectory(path))
            If '##class(%File).CopyFile(copy, path, 0, .rc) {
                Set sc = $system.Status.AppendStatus(sc, $$$ERROR($$$GeneralError, "Cannot copy back "_path_" (error "_$get(rc)_")"))
            }
            Set copiedBack(path) = ""
        }
    }
    Quit $system.Status.AppendStatus(sc, ..Rebuild(deletion.Namespace, .rebuild))
}

/// Build the indexes of the restored objects rebuild(class, id), each for its own ID only.
/// Runs in the analysed namespace.
ClassMethod Rebuild(namespace As %String, ByRef rebuild) As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set sc = $$$OK, class = ""
    For {
        Set class = $order(rebuild(class))
        Quit:class=""
        Set id = ""
        For {
            Set id = $order(rebuild(class, id))
            Quit:id=""
            Set sc = $system.Status.AppendStatus(sc, $classmethod(class, "%BuildIndices", "", 0, 0, 1, id, id))
        }
    }
    Quit sc
}

/// Dynamic SQL without privilege checks, usable in a namespace without byte-hunter
ClassMethod Exec(sql As %String, args...) As %SQL.StatementResult [ Private ]
{
    Set statement = ##class(%SQL.Statement).%New()
    $$$ThrowOnError(statement.%Prepare(sql, 0))
    Set rs = statement.%Execute(args...)
    If rs.%SQLCODE < 0 {
        $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
    }
    Quit rs
}

/// The next row of <var>rs</var>, 0 at its end; throws when fetching failed, so that a part is never taken
/// for the whole (a reference not read could get its stream or object deleted)
ClassMethod Fetch(rs As %SQL.StatementResult) As %Boolean [ Private ]
{
    Quit:rs.%Next() 1
    If rs.%SQLCODE < 0 {
        $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
    }
    Quit 0
}

}
