/// The stream references of the namespaces, read once per orphan scan and used by the stream analyzers
/// (global-streams, file-streams). With a namespace filter only of the judged namespaces and those that may
/// refer to their streams (see Mark), unless an analyzer asks for all: every stream property of every class with an extent, read through SQL,
/// which returns each reference in full, $lb(id, class, location): embedded streams, %Stream.Object
/// references, streams in serial objects, lists and arrays of streams. Also the message headers whose body
/// is a stream. In ^||bh.r, which the Scanner clears:
/// <ul>
/// <li>global streams, keyed by database and location ("dirkey|^Location"): ("seen", key, ns),
/// ("mark", key, id), ("hold", key, id) = $lb(body class, confidence) for streams so far only orphan bodies
/// refer to, ("writers", key, extent) = $lb(class, depth), ("notsure", key) = why some references could not be read;</li>
/// <li>file streams, keyed by file name: ("file", name) when an object refers to it, ("filehold", name) =
/// $lb(body class, confidence) when only orphan bodies do, ("fileref", ns, folder, name) = class of the
/// object for file references with a known folder (* for the namespace's default), ("folder", ns, folder,
/// class) for the folders classes write file streams to, and ("fileunsure", ns) = why some file references
/// of a namespace could not be read.</li>
/// </ul>
/// Code that runs in an analysed namespace only calls this class's own methods and % classes.
Class isc.bytehunter.orphans.References Extends %RegisteredObject
{

/// Where standalone global streams go
Parameter SHARED = "^CacheStream";

/// The analyzer the references are read for: its progress, its scan
Property Analyzer As isc.bytehunter.orphans.Analyzer;

/// Read(namespace) = "" for the namespaces read in this scan already
Property Read As %String [ MultiDimensional ];

/// The orphan bodies of the interop analyzer were collected
Property BodiesRead As %Boolean [ InitialExpression = 0, Private ];

/// Failed(namespace) = why the namespace could not be read
Property Failed As %String [ MultiDimensional ];

/// Seconds reading took
Property Seconds As %Numeric [ InitialExpression = 0 ];

/// Timings per namespace, for verbose runs
Property Timings As %String [ MultiDimensional ];

/// Reads already done: the same query on the same databases gives the same references
Property Done As %String [ MultiDimensional, Private ];

/// Read the references, skipping the namespaces read in this scan already. <var>scope</var>: "all" every
/// namespace; "judged" the judged namespaces (every namespace without a namespace filter); "related" the
/// judged ones, then the namespaces that resolve one of the stream globals they judge to the same database
/// (see isc.bytehunter.orphans.Analyzer:Seeing): a reference in any other cannot point there.
/// <var>analyzer</var> reports the progress, from <var>from</var> to <var>to</var> of its own part.
Method Mark(analyzer As isc.bytehunter.orphans.Analyzer, from As %Numeric, to As %Numeric, scope As %String = "related")
{
    Set ..Analyzer = analyzer, judge = analyzer.Namespaces()
    $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.list))
    If (scope '= "all") && (judge '= "") {
        Kill list
        For i = 1:1:$length(judge, ",") {
            Set ns = $piece(judge, ",", i)
            Set:ns'="" list(ns) = ""
        }
    }
    Set related = (scope = "related") && (judge '= ""), half = from + ((to - from) / 2)
    Do ..ReadList(.list, from, $select(related: half, 1: to))
    Quit:'related
    Do ..Judged(judge, .wanted)
    Merge skip = ..Read
    Do analyzer.Seeing(.wanted, .skip, .more)
    Do analyzer.ShowRelated("stream globals", .more)
    Do ..ReadList(.more, half, to)
}

/// Read the namespaces in <var>list</var> not read yet
Method ReadList(ByRef list, from As %Numeric, to As %Numeric) [ Private ]
{
    Set started = $zhorolog, ns = "", total = 0
    For {
        Set ns = $order(list(ns))
        Quit:ns=""
        If $data(..Read(ns)) {
            Kill list(ns)
            Continue
        }
        Set total = total + 1
    }
    Quit:'total
    Do:'..BodiesRead ..OrphanBodies()
    Set ..BodiesRead = 1
    Set ns = "", done = 0
    For {
        Set ns = $order(list(ns))
        Quit:ns=""
        Set start = from + ((to - from) * done / total), end = from + ((to - from) * (done + 1) / total)
        Do ..Report(start, "Reading stream references in "_ns)
        Set error = ..MarkNamespace(ns, start, end)
        Set:error'="" ..Failed(ns) = error
        Do ..Collect(ns)
        Set ..Read(ns) = "", done = done + 1
    }
    Set seconds = $zhorolog - started, ..Seconds = ..Seconds + seconds
    Do:..Verbose() ..ShowTimings(seconds, total)
}

/// wanted(key) = location for the stream globals with streams in them, in non-system databases, that a
/// judged namespace sees
Method Judged(judge As %String, Output wanted) [ Private ]
{
    Kill wanted
    Do ##class(isc.bytehunter.collect.Databases).Directories(, .names)
    Set key = ""
    For {
        Set key = $order(^||bh.r("seen", key))
        Quit:key=""
        Set db = $get(names($piece(key, "|")))
        If (db="") || ##class(isc.bytehunter.collect.Databases).IsSystem(db) {
            Continue
        }
        Set (ns, found) = ""
        For {
            Set ns = $order(^||bh.r("seen", key, ns))
            Quit:ns=""
            If (","_judge_",")[(","_ns_",") {
                Set found = ns
                Quit
            }
        }
        Continue:found=""
        Set location = $piece(key, "|", 2, *)
        If $data(@("^|"""_found_"""|"_$extract(location, 2, *)))<10 {
            Continue
        }
        Set wanted(key) = location
    }
}

/// For deleting (see GlobalStreams:Verify): read the references to the stream global <var>key</var> again,
/// in the namespaces that resolve its <var>location</var> to the same database. Stricter than a scan: a
/// reference from an orphaned body counts too. Then ^||bh.r("mark", key, id) are the streams something refers
/// to. Returns why the global cannot be judged, "" when it can. Kill ^||bh.r when done.
Method Check(key As %String, location As %String) As %String
{
    Kill ^||bh.r
    Set ..BodiesRead = 1, wanted(key) = location
    Do ##class(isc.bytehunter.orphans.Analyzer).Seeing(.wanted, .none, .list)
    Quit:'$data(list) "no namespace sees "_location_" in that database any more"
    Do ..ReadList(.list, 0, 0)
    Set ns = ""
    For {
        Set ns = $order(..Failed(ns), 1, error)
        Quit:ns=""
        Return "namespace "_ns_" could not be read: "_error
    }
    Quit:$data(^||bh.r("notsure", key), why) "the references of "_why_" could not be read"
    Quit ""
}

/// For deleting stream files (see FileStreams:Verify): read the references of every namespace again, since a
/// file can be referenced by its path from any of them. Stricter than a scan: a reference from an orphaned body
/// counts too. Then ^||bh.r("file", name) are the files something refers to. Returns why the files cannot be
/// judged, "" when they can. Kill ^||bh.r when done.
Method CheckFiles() As %String
{
    Kill ^||bh.r
    Set ..BodiesRead = 1
    $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.list))
    Do ..ReadList(.list, 0, 0)
    Set ns = ""
    For {
        Set ns = $order(..Failed(ns), 1, error)
        Quit:ns=""
        Return "namespace "_ns_" could not be read: "_error
    }
    Set ns = ""
    For {
        Set ns = $order(^||bh.r("fileunsure", ns), 1, why)
        Quit:ns=""
        Return "the file references of "_why_" could not be read"
    }
    Quit ""
}

/// Progress of the analyzer the references are read for; none when reading for a deletion
Method Report(fraction As %Numeric, text As %String) [ Private ]
{
    Do:$isobject(..Analyzer) ..Analyzer.Progress(fraction, text)
}

Method Verbose() As %Boolean [ Private ]
{
    Quit $isobject(..Analyzer) && ..Analyzer.Scanner.Verbose
}

/// True when every namespace was read
Method ReadAll() As %Boolean
{
    $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.list))
    Set ns = ""
    For {
        Set ns = $order(list(ns))
        Quit:ns=""
        Return:'$data(..Read(ns)) 0
    }
    Quit 1
}

/// Write the timings of a verbose run
Method ShowTimings(seconds As %Numeric, namespaces As %Integer)
{
    Write "Stream references: ", $fnumber(seconds, "", 1), " s for ", namespaces, " namespaces", !
    For i = $get(..Timings("shown")) + 1:1:$get(..Timings) {
        Write ..Timings(i), !
    }
    Set ..Timings("shown") = $get(..Timings)
}

/// "directory key|location", see isc.bytehunter.orphans.Analyzer
ClassMethod Key(namespace As %String, location As %String) As %String
{
    Quit ##class(isc.bytehunter.orphans.Analyzer).Key(namespace, location)
}

/// ^||bh.r("body", key, id) = $lb(class, confidence) for the bodies the interop analyzer found orphaned in
/// this scan, keyed like the stream references: by the place of their extent's data global
Method OrphanBodies() [ Private ]
{
    Set candidates = ##class(isc.bytehunter.data.OrphanScan).#CANDIDATES, scan = ..Analyzer.ScanId()
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID, Namespace, Target, Confidence FROM isc_bytehunter_data.OrphanFinding"
        _ " WHERE Scan = ? AND Analyzer = 'interop' AND Kind = 'body-without-header' AND Orphans > 0", scan)
    While ..Fetch(rs) {
        Set key = ..Key(rs.Namespace, ..DataLocation(rs.Namespace, rs.Target))
        Continue:key=""
        Set value = $listbuild(rs.Target, rs.Confidence), id = ""
        For {
            Set id = $order(@candidates@(scan, rs.ID, id))
            Quit:id=""
            Set ^||bh.r("body", key, id) = value
        }
    }
}

/// Read the references in <var>namespace</var>, one class at a time. Returns why the namespace could
/// not be read at all, "" when it could. <var>from</var> and <var>to</var>: its part of the progress.
Method MarkNamespace(namespace As %String, from As %Numeric, to As %Numeric) As %String [ Private ]
{
    Set started = $zhorolog
    Try {
        Do ..Fields(namespace, .queries)
        If ##class(%EnsembleMgr).IsEnsembleNamespace(namespace) {
            Do ..HeaderStreams(namespace)
        }
    } Catch ex {
        Return $system.Status.GetOneErrorText(ex.AsStatus())
    }
    // the extents with orphan bodies, by their data location in this namespace
    Set key = ""
    For {
        Set key = $order(^||bh.r("body", key))
        Quit:key=""
        Set location = $piece(key, "|", 2, *)
        Set:..Key(namespace, location)=key bodies(location) = key
    }
    // whole tables first; the fields subclasses add in a shared extent come from one walk of the extent
    Set count = $order(queries(""), -1), fields = $zhorolog - started, started = $zhorolog
    For n = 1:1:count {
        Set query = queries(n)
        If $listget(query, 5) = "id" {
            Set extents($list(query, 3), $list(query, 1)) = query
            Continue
        }
        If ..AlreadyRead(namespace, $list(query, 2), $list(query, 3), $list(query, 4)) {
            Continue
        }
        Do:n#20=0 ..Report(from + ((to - from) * n / count / 2), "Reading stream references in "_namespace_": "_$list(query, 1))
        Set time = $zhorolog
        Try {
            Do ..ReadQuery(namespace, query, .bodies)
        } Catch ex {
            Do ..Unsure(namespace, query, ex)
        }
        Do ..Timing(.slowest, $list(query, 1), $zhorolog - time)
    }
    Set location = "", (done, total) = 0
    For {
        Set location = $order(extents(location))
        Quit:location=""
        Set total = total + 1
    }
    For {
        Set location = $order(extents(location))
        Quit:location=""
        Do ..Report(from + ((to - from) * (0.5 + (done / total / 2))), "Reading stream references in "_namespace_": the subclasses in "_location)
        Set done = done + 1, time = $zhorolog
        Kill group
        Merge group = extents(location)
        Set (class, sql, locations) = ""
        For {
            Set class = $order(group(class), 1, query)
            Quit:class=""
            Set sql = sql _ $list(query, 2) _ ";", locations = locations _ $list(query, 4)
        }
        If ..AlreadyRead(namespace, sql, location, locations) {
            Continue
        }
        Try {
            Do ..ReadExtent(namespace, location, .group, .bodies)
        } Catch ex {
            Set class = ""
            For {
                Set class = $order(group(class), 1, query)
                Quit:class=""
                Do ..Unsure(namespace, query, ex)
            }
        }
        Do ..Timing(.slowest, "the subclasses in "_location, $zhorolog - time)
    }
    If ..Verbose() {
        Set line = "     " _ namespace _ ": classes " _ $fnumber(fields, "", 1) _ " s, references of " _ count _ " classes " _ $fnumber($zhorolog - started, "", 1) _ " s"
        Set time = "", shown = 0
        For {
            Set time = $order(slowest(time), -1)
            If (time="") || (shown=3) {
                Quit
            }
            Set label = ""
            For {
                Set label = $order(slowest(time, label))
                If (label="") || (shown=3) {
                    Quit
                }
                Set line = line _ $select(shown: ", ", 1: "; slowest: ") _ label _ " " _ $fnumber(time, "", 1) _ " s"
                Set shown = shown + 1
            }
        }
        Set ..Timings($increment(..Timings)) = line
    }
    Quit ""
}

/// True when the same <var>sql</var> was read in a namespace where <var>dataLocation</var> and the
/// stream <var>locations</var> are in the same databases: a database several namespaces share is read once
Method AlreadyRead(namespace As %String, sql As %String, dataLocation As %String, locations As %List) As %Boolean [ Private ]
{
    Set key = ..Key(namespace, dataLocation)
    Quit:key="" 0
    Set ptr = 0
    While $listnext(locations, ptr, location) {
        Set:location'="" key = key _ "," _ ..Key(namespace, location)
    }
    Set key = $zcrc(sql _ "|" _ key, 7) _ "|" _ $length(sql)
    Quit:$data(..Done(key)) 1
    Set ..Done(key) = namespace
    Quit 0
}

/// The locations the streams of a query's class may be in are not judged: some references could not be read
Method Unsure(namespace As %String, query As %List, ex As %Exception.AbstractException) [ Private ]
{
    Set ptr = 0, list = $list(query, 4)
    Set why = $list(query, 1)_": "_$system.Status.GetOneErrorText(ex.AsStatus())
    While $listnext(list, ptr, location) {
        Set:location'="" ^||bh.r("unsure", namespace, location) = why
    }
    Set:$listget(query, 6) ^||bh.r("fileunsure", namespace) = why
}

/// Keep the slowest steps, for verbose runs
ClassMethod Timing(ByRef slowest, label As %String, seconds As %Numeric) [ Private ]
{
    Quit:seconds<0.5
    Set slowest(seconds, label) = ""
}

/// Move what was read in <var>namespace</var> to keys by database and location
Method Collect(namespace As %String) [ Private ]
{
    Set ^||bh.r("where", ..#SHARED) = ""
    For global = "raw", "held", "writer", "unsure" {
        Set ref = $name(^||bh.r(global, namespace)), location = ""
        For {
            Set location = $order(@ref@(location))
            Quit:location=""
            Set ^||bh.r("where", location) = ""
        }
    }
    Set location = ""
    For {
        Set location = $order(^||bh.r("where", location))
        Quit:location=""
        Set key = ..Key(namespace, location)
        Continue:key=""
        Set ^||bh.r("seen", key, namespace) = ""
        Merge ^||bh.r("mark", key) = ^||bh.r("raw", namespace, location)
        Merge ^||bh.r("writers", key) = ^||bh.r("writer", namespace, location)
        If $data(^||bh.r("unsure", namespace, location), why) {
            Set ^||bh.r("notsure", key) = why
        }
        Set id = ""
        For {
            Set id = $order(^||bh.r("held", namespace, location, id), 1, held)
            Quit:id=""
            Set:'$data(^||bh.r("hold", key, id)) ^||bh.r("hold", key, id) = held
        }
    }
    Kill ^||bh.r("where"), ^||bh.r("raw", namespace), ^||bh.r("held", namespace), ^||bh.r("writer", namespace), ^||bh.r("unsure", namespace)
}

/// Data location of <var>class</var> in <var>namespace</var>. Runs in the analysed namespace.
ClassMethod DataLocation(namespace As %String, class As %String) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set storage = ##class(%Dictionary.CompiledStorage).%OpenId(class_"||Default")
    Quit $select($isobject(storage): storage.DataLocation, 1: "")
}

/// kinds(class) = "global", "object" (%Stream.Object: any stream) or "file" for the stream classes.
/// Runs in the analysed namespace.
ClassMethod StreamKinds(Output kinds) [ Private ]
{
    Kill kinds
    Set rs = ..Exec("SELECT ID, PrimarySuper FROM %Dictionary.CompiledClass WHERE ClassType = 'stream'")
    While ..Fetch(rs) {
        Set supers = rs.PrimarySuper
        Continue:supers'["~%Stream.Object~"
        Set kinds(rs.ID) = $select(rs.ID="%Stream.Object": "object",
            (supers["~%Stream.FileBinary~")||(supers["~%Stream.FileCharacter~")||(supers["~%Library.FileStreamAdaptor~"): "file",
            1: "global")
    }
}

/// queries(n) = $lb(class, sql, data location, locations its streams may be in, mode, has file streams, serial columns
/// (see AddRow)) for every class with an
/// extent that introduces stream fields, and the stream globals classes write to (see AddWriter).
/// Runs in the analysed namespace.
ClassMethod Fields(namespace As %String, Output queries) [ Private ]
{
    Kill queries
    New $Namespace
    Set $Namespace = namespace
    Set rs = ..Exec("SELECT ID, ClassType, SqlSchemaName, SqlTableName, PrimarySuper, NoExtent FROM %Dictionary.CompiledClass"
        _ " WHERE ClassType = 'persistent' OR ClassType = 'serial'")
    While ..Fetch(rs) {
        // the class dictionary: code, whose streams (method implementations) are not stream globals
        Continue:$extract(rs.ID, 1, 12)="%Dictionary."
        Set class(rs.ID) = $listbuild(rs.ClassType, rs.SqlSchemaName, rs.SqlTableName, rs.PrimarySuper, rs.NoExtent)
    }
    Set rs = ..Exec("SELECT parent, DataLocation, StreamLocation, Type FROM %Dictionary.CompiledStorage")
    While ..Fetch(rs) {
        If $data(class(rs.parent)) && '$data(storage(rs.parent)) {
            Set storage(rs.parent) = $listbuild(rs.DataLocation, rs.StreamLocation, rs.Type)
        }
    }
    // stream properties, and properties holding a serial object that may hold streams
    Do ..StreamKinds(.kinds)
    // per class: by the parent key this reads only the properties of these classes, a fifth of all
    Set statement = ##class(%SQL.Statement).%New()
    $$$ThrowOnError(statement.%Prepare("SELECT Name, Type, Collection, SqlFieldName FROM %Dictionary.CompiledProperty WHERE parent = ? AND Storable = 1", 0))
    Set cls = ""
    For {
        Set cls = $order(class(cls))
        Quit:cls=""
        Set rs = statement.%Execute(cls)
        If rs.%SQLCODE < 0 {
            $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
        }
        While ..Fetch(rs) {
            Set kind = $select(rs.Type="": "", 1: $get(kinds(rs.Type)))
            If kind = "" {
                // a property without a type (%Monitor.System.Sample.* classes) holds no stream; a serial
                // object may, also in a list or array of them
                If (rs.Type'="") && ($listget($get(class(rs.Type)), 1)="serial") {
                    Set serials(cls, rs.Name) = $listbuild(rs.Type, rs.Collection, rs.SqlFieldName)
                }
            } Else {
                Set streams(cls, rs.Name) = $listbuild(kind, rs.Collection, rs.SqlFieldName, rs.Type)
            }
        }
    }

    Set (cls, n) = ""
    For {
        Set cls = $order(class(cls), 1, info)
        Quit:cls=""
        Set streamLocation = $listget($get(storage(cls)), 2)
        If $list(info, 1) = "serial" {
            If $data(streams(cls)) && (streamLocation'="") {
                Do ..AddWriter(namespace, streamLocation, "serial "_cls, cls, 0)
            }
            Continue
        }
        If $list(info, 5) || ($list(info, 3)="") {
            Continue
        }
        // the extent's identity: its data location, or the class for custom storage without one
        Set dataLocation = $listget($get(storage(cls)), 1)
        Set:dataLocation="" dataLocation = cls
        Set table = """" _ $list(info, 2) _ """.""" _ $list(info, 3) _ """"
        // the nearest superclass with an extent reads the fields it has, for this class's objects too
        Set super = "", supers = $list(info, 4)
        For i = 3:1:$length(supers, "~") {
            Set candidate = $piece(supers, "~", i)
            If (candidate="") || '$data(class(candidate), superInfo) {
                Continue
            }
            If ($list(superInfo, 1) = "persistent") && '$list(superInfo, 5) && ($list(superInfo, 3) '= "") {
                Set super = candidate
                Quit
            }
        }
        Set (fields, locations) = "", (hasStreams, hasFiles) = 0
        Set property = ""
        For {
            Set property = $order(streams(cls, property), 1, stream)
            Quit:property=""
            Set location = ..LocationParameter(cls, property)
            If $list(stream, 1) = "file" {
                // the folder of a file stream property, * for the namespace's default
                Set ^||bh.r("folder", namespace, $select(location="": "*", 1: location), cls) = "", hasFiles = 1
            } Else {
                Set hasStreams = 1
                Do:location'="" ..AddWriter(namespace, location, dataLocation, cls, $length(supers, "~"))
                Set:location'="" locations = locations _ $listbuild(location)
            }
            // %Stream.Object holds any stream, a file stream too
            If $list(stream, 1)="object" {
                Set locations = locations _ $listbuild(..#SHARED), hasFiles = 1
            }
            If (super'="") && $data(streams(super, property)) {
                Continue
            }
            If $list(stream, 2) = "array" {
                // an array is a child table: Table_Property, with the stream in the Property column
                Set n = n + 1, queries(n) = $listbuild(cls, "SELECT %ID, """_$list(stream, 3)_""" FROM """_$list(info, 2)_"""."""_$list(info, 3)_"_"_$list(stream, 3)_"""",
                    dataLocation, $listbuild(streamLocation, ..#SHARED) _ locations, "", ($list(stream, 1) '= "global"))
            } Else {
                Set fields = fields _ ", """ _ $list(stream, 3) _ """"
            }
        }
        // serial objects holding streams, at any depth: the whole serial column, unpacked by the serial
        // classes' storage (see Decode); a list of them is one column, an array a child table
        Set property = "", decode = ""
        For {
            Set property = $order(serials(cls, property), 1, serial)
            Quit:property=""
            Set graph = ..SerialGraph(namespace, $list(serial, 1), .streams, .serials, .storage, 0)
            Continue:'$list(graph, 1)
            Set locations = locations _ $list(graph, 2)
            Set:$list(graph, 3) hasFiles = 1
            Set:$list(graph, 4) hasStreams = 1
            If $list(graph, 5) '= "" {
                // cannot be read: the stream globals its streams may be in are not judged
                Do ..Unreadable(namespace, $list(graph, 2), $list(graph, 3), cls_"."_property_": "_$list(graph, 5))
                Continue
            }
            If (super'="") && $data(serials(super, property)) {
                Continue
            }
            If $list(serial, 2) = "array" {
                Set n = n + 1, queries(n) = $listbuild(cls, "SELECT %ID, """_$list(serial, 3)_""" FROM """_$list(info, 2)_"""."""_$list(info, 3)_"_"_$list(serial, 3)_"""",
                    dataLocation, $listbuild(streamLocation, ..#SHARED) _ $list(graph, 2), "", $list(graph, 3), $listbuild($listbuild(2, $list(serial, 1), "")))
                Continue
            }
            Set fields = fields _ ", """ _ $list(serial, 3) _ """"
            Set decode = decode _ $listbuild($listbuild($length(fields, ","), $list(serial, 1), $list(serial, 2)))
        }
        If hasStreams && (streamLocation'="") {
            Do ..AddWriter(namespace, streamLocation, dataLocation, cls, $length(supers, "~"))
        }
        Continue:fields=""
        // a subclass in the extent of its superclass, with default storage: its table has no extent of
        // its own to scan, so its objects are found in one walk of the extent and read by ID
        If (super '= "") && ($listget($get(storage(cls)), 3) = "%Storage.Persistent") && ($listget($get(storage(super)), 1) = dataLocation) {
            Set n = n + 1, queries(n) = $listbuild(cls, "SELECT %ID" _ fields _ " FROM " _ table _ " WHERE %ID = ?", dataLocation, $listbuild(streamLocation, ..#SHARED) _ locations, "id", hasFiles, decode)
            Continue
        }
        Set n = n + 1, queries(n) = $listbuild(cls, "SELECT %ID" _ fields _ " FROM " _ table, dataLocation, $listbuild(streamLocation, ..#SHARED) _ locations, "", hasFiles, decode)
    }
}

/// What the serial class <var>class</var> holds, with the serial objects in it, at any depth:
/// $lb(holds streams, the stream globals they may be in, file streams, global streams, why it cannot be read).
/// Writes ^||bh.r("layout", namespace, class) = $lb($lb(position, "stream" or "serial", collection, type,
/// location, kind), ...) for Decode. Runs in the analysed namespace.
ClassMethod SerialGraph(namespace As %String, class As %String, ByRef streams, ByRef serials, ByRef storage, depth As %Integer) As %List [ Private ]
{
    Quit:depth>20 $listbuild(1, "", 0, 0, "serial objects nested more than 20 deep")
    If $data(^||bh.r("graph", namespace, class), known) {
        // a serial class that holds itself, in a list: counted where it started
        Quit $select(known="busy": $listbuild(0, "", 0, 0, ""), 1: known)
    }
    Set ^||bh.r("graph", namespace, class) = "busy"
    Set (has, files, globals) = 0, (locations, why, layout) = ""
    Set streamLocation = $listget($get(storage(class)), 2), positionsWhy = ..Positions(class, .positions)
    Set property = ""
    For {
        Set property = $order(streams(class, property), 1, stream)
        Quit:property=""
        Set has = 1, kind = $list(stream, 1), location = ..LocationParameter(class, property)
        If kind = "file" {
            Set files = 1, ^||bh.r("folder", namespace, $select(location="": "*", 1: location), class) = ""
        } Else {
            Set globals = 1, location = $select(location'="": location, 1: streamLocation)
            Set:location'="" locations = locations _ $listbuild(location)
            Set:location="" why = $select(why'="": why, 1: class_" has no stream location")
            // %Stream.Object holds any stream: its ID alone does not tell where
            If kind = "object" {
                Set locations = locations _ $listbuild(..#SHARED), files = 1
            }
        }
        Set:$list(stream, 2)="array" why = $select(why'="": why, 1: "an array of streams in serial class "_class)
        Set:'$data(positions(property)) why = $select(why'="": why, 1: positionsWhy_$select(positionsWhy'="": "", 1: "no storage position for "_class_"."_property))
        Set layout = layout _ $listbuild($listbuild($get(positions(property)), "stream", $list(stream, 2), $list(stream, 4), location, kind))
    }
    For {
        Set property = $order(serials(class, property), 1, serial)
        Quit:property=""
        Set inner = ..SerialGraph(namespace, $list(serial, 1), .streams, .serials, .storage, depth + 1)
        Continue:'$list(inner, 1)
        Set has = 1, locations = locations _ $list(inner, 2)
        Set:$list(inner, 3) files = 1
        Set:$list(inner, 4) globals = 1
        Set:why="" why = $list(inner, 5)
        Set:$list(serial, 2)="array" why = $select(why'="": why, 1: "an array of serial objects in serial class "_class)
        Set:'$data(positions(property)) why = $select(why'="": why, 1: positionsWhy_$select(positionsWhy'="": "", 1: "no storage position for "_class_"."_property))
        Set layout = layout _ $listbuild($listbuild($get(positions(property)), "serial", $list(serial, 2), $list(serial, 1)))
    }
    Set ^||bh.r("layout", namespace, class) = layout
    Set result = $listbuild(has, locations, files, globals, why)
    Set ^||bh.r("graph", namespace, class) = result
    Quit result
}

/// positions(property) = where a serial class's default storage keeps each property in the serial state.
/// Returns why they cannot be told, "" when they can. Runs in the analysed namespace.
ClassMethod Positions(class As %String, Output positions) As %String [ Private ]
{
    Kill positions
    Set storage = ##class(%Dictionary.CompiledStorage).%OpenId(class_"||Default", 0)
    Quit:'$isobject(storage) "serial class "_class_" has no default storage"
    For i = 1:1:storage.Data.Count() {
        Set data = storage.Data.GetAt(i)
        Continue:data.Structure'="listnode"
        For j = 1:1:data.Values.Count() {
            Set value = data.Values.GetAt(j)
            Set positions(value.Value) = value.Name
        }
    }
    Quit $select($data(positions): "", 1: "serial class "_class_" keeps no serial state in its storage")
}

/// The stream globals in <var>locations</var> are not judged in <var>namespace</var>, nor its stream files when
/// <var>files</var>: some of their references cannot be read
ClassMethod Unreadable(namespace As %String, locations As %List, files As %Boolean, why As %String) [ Private ]
{
    Set ptr = 0
    While $listnext(locations, ptr, location) {
        Set:location'="" ^||bh.r("unsure", namespace, location) = why
    }
    Set:files ^||bh.r("fileunsure", namespace) = why
}

/// The references in a serial column: <var>value</var> holds serial objects of <var>class</var>, one
/// (<var>collection</var> "") or a list of them. Runs in the analysed namespace.
ClassMethod Decode(namespace As %String, value As %String, class As %String, collection As %String, held As %List, owner As %String, depth As %Integer) [ Private ]
{
    Quit:(value="")||'$listvalid(value)
    If depth > 20 {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "serial objects nested more than 20 deep"))
    }
    If collection '= "list" {
        Do ..DecodeState(namespace, value, class, held, owner, depth)
        Quit
    }
    // a list element is $lb(state) or, for a subclass, $lb(state, class)
    Set ptr = 0
    While $listnext(value, ptr, element) {
        If '$data(element) || (element = "") || '$listvalid(element) {
            Continue
        }
        Set actual = $listget(element, 2)
        Do ..DecodeState(namespace, $listget(element, 1), $select(actual'="": actual, 1: class), held, owner, depth)
    }
}

/// The references in one serial object's state, by the layout of its class (see SerialGraph)
ClassMethod DecodeState(namespace As %String, state As %String, class As %String, held As %List, owner As %String, depth As %Integer) [ Private ]
{
    Quit:(state="")||'$listvalid(state)
    If '$data(^||bh.r("layout", namespace, class), layout) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "the serial objects of class "_class_" cannot be read"))
    }
    Set ptr = 0
    While $listnext(layout, ptr, item) {
        Set value = $listget(state, $list(item, 1))
        Continue:value=""
        If $list(item, 2) = "serial" {
            Do ..Decode(namespace, value, $list(item, 4), $list(item, 3), held, owner, depth + 1)
            Continue
        }
        If $list(item, 3) '= "list" {
            Do ..StreamValue(namespace, value, item, held, owner)
            Continue
        }
        Set p = 0
        While $listnext(value, p, element) {
            Do:$get(element)'="" ..StreamValue(namespace, element, item, held, owner)
        }
    }
}

/// One stream reference in a serial object's state: a bare ID in the property's location, or an OID
ClassMethod StreamValue(namespace As %String, value As %String, item As %List, held As %List, owner As %String) [ Private ]
{
    If (value ? 1.N) || '$listvalid(value) {
        Set oid = $listbuild(value, $list(item, 4), $list(item, 5))
    } Else {
        Set oid = value
        Set:$listget(oid, 3)="" $list(oid, 3) = $list(item, 5)
    }
    Do ..AddReference(namespace, oid, held, owner)
    // %Stream.Object: a stream saved on its own may be meant too
    Do:$list(item, 6)="object" ..AddReference(namespace, $listbuild($list(oid, 1), "", ..#SHARED), held, owner)
}


/// ^||bh.r("writer", ns, location, extent) = $lb(class, depth): of the classes in an extent that write
/// to <var>location</var>, the one closest to the root. Runs in the analysed namespace.
ClassMethod AddWriter(namespace As %String, location As %String, extent As %String, class As %String, depth As %Integer) [ Private ]
{
    Set current = $get(^||bh.r("writer", namespace, location, extent))
    Quit:(current'="")&&($list(current, 2)<=depth)
    Set ^||bh.r("writer", namespace, location, extent) = $listbuild(class, depth)
}

/// The LOCATION parameter of a stream property, "" when it has none. Runs in the analysed namespace.
ClassMethod LocationParameter(class As %String, property As %String) As %String [ Private ]
{
    Set compiled = ##class(%Dictionary.CompiledProperty).%OpenId(class_"||"_property, 0)
    Quit:'$isobject(compiled) ""
    Quit compiled.Parameters.GetAt("LOCATION")
}

/// Read the references of one query into ^||bh.r("raw", ns, location, id), or ^||bh.r("held", ns, location, id)
/// = $lb(body class, confidence) when only an orphan body refers to the stream so far. <var>bodies</var>(data
/// location) = key of the orphan bodies in ^||bh.r("body"). Runs in the analysed namespace.
ClassMethod ReadQuery(namespace As %String, query As %List, ByRef bodies) [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set body = $select($list(query, 3)="": "", 1: $get(bodies($list(query, 3))))
    Set rs = ..Exec($list(query, 2))
    While ..Fetch(rs) {
        Set held = ""
        // the ID of an array element is "parent||key"
        Set:body'="" held = $get(^||bh.r("body", body, $piece(rs.%GetData(1), "||")))
        Do ..AddRow(namespace, rs, held, $list(query, 1), $listget(query, 7))
    }
}

/// The fields subclasses add, for the objects in the extent at <var>location</var>: default storage puts
/// "~Sub~Class~" (the classes below the root) first in the data node, so one walk finds the objects of
/// each class in <var>group</var>(class) = query, which reads them by ID. Runs in the analysed namespace.
ClassMethod ReadExtent(namespace As %String, location As %String, ByRef group, ByRef bodies) [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set body = $get(bodies(location)), id = ""
    For {
        Set value = ""
        Set id = $order(@location@(id), 1, value)
        Quit:id=""
        Continue:'$listvalid(value)
        Set names = $listget(value, 1)
        Continue:$extract(names)'="~"
        If '$data(chain(names), classes) {
            Set classes = ""
            For i = 2:1:$length(names, "~") - 1 {
                Set class = $piece(names, "~", i)
                If (class'="") && $data(group(class)) {
                    Set classes = classes _ $listbuild(class)
                }
            }
            Set chain(names) = classes
        }
        Continue:classes=""
        Set held = $select(body="": "", 1: $get(^||bh.r("body", body, id)))
        Set ptr = 0
        While $listnext(classes, ptr, class) {
            If '$data(statements(class), statement) {
                Set statement = ##class(%SQL.Statement).%New()
                $$$ThrowOnError(statement.%Prepare($list(group(class), 2), 0))
                Set statements(class) = statement
            }
            Set rs = statement.%Execute(id)
            If rs.%SQLCODE < 0 {
                $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
            }
            Do:..Fetch(rs) ..AddRow(namespace, rs, held, class, $listget(group(class), 7))
            }
    }
}

/// The references in the stream columns (2 and up) of a row of <var>owner</var>; <var>decode</var> lists the
/// serial columns, $lb($lb(column, serial class, collection), ...) (see Decode). Runs in the analysed namespace.
ClassMethod AddRow(namespace As %String, rs As %SQL.StatementResult, held As %List, owner As %String, decode As %List = "") [ Private ]
{
    Set ptr = 0
    While $listnext(decode, ptr, serial) {
        Set serials($list(serial, 1)) = serial
    }
    For i = 2:1:rs.%ResultColumnCount {
        Set value = rs.%GetData(i)
        Continue:(value="")||'$listvalid(value)
        If $data(serials(i), serial) {
            Do ..Decode(namespace, value, $list(serial, 2), $list(serial, 3), held, owner, 0)
            Continue
        }
        Set first = $listget(value, 1)
        If (first '= "") && $listvalid(first) {
            // a list of streams
            Set ptr = 0
            While $listnext(value, ptr, element) {
                If $data(element) && (element'="") && $listvalid(element) {
                    Do ..AddReference(namespace, element, held, owner)
                }
            }
        } Else {
            Do ..AddReference(namespace, value, held, owner)
        }
    }
}

/// One reference $lb(id, class, location) of an object of <var>owner</var>. Runs in the analysed namespace.
ClassMethod AddReference(namespace As %String, oid As %List, held As %List, owner As %String) [ Private ]
{
    Set id = $listget(oid, 1), class = $listget(oid, 2), location = $listget(oid, 3)
    Quit:id=""
    If ($extract(location) = "^") && ($extract(location, 2) '= "|") {
        If held = "" {
            Set ^||bh.r("raw", namespace, location, id) = ""
            Kill ^||bh.r("held", namespace, location, id)
        } ElseIf '$data(^||bh.r("raw", namespace, location, id)) {
            Set ^||bh.r("held", namespace, location, id) = held
        }
    }
    // file streams, by file name. Any ID that is not a number counts: a file stream assigned to a
    // %Stream.Object property is copied as a file, while SQL gives the class's stream global as its location.
    Quit:id?1.N
    Set name = ..FileName(id, class, oid, .folder)
    Quit:name=""
    If held = "" {
        Set ^||bh.r("file", name) = ""
        Kill ^||bh.r("filehold", name)
    } ElseIf '$data(^||bh.r("file", name)) {
        Set ^||bh.r("filehold", name) = held
    }
    // where the file is: the folder in the ID, the location (a folder), or * for the namespace's default;
    // unknown for a copy in a %Stream.Object property
    Set:folder="" folder = $select($extract(location)="^": "", location="": "*", 1: location)
    If (folder'="") && (owner'="") {
        Set ^||bh.r("fileref", namespace, folder, name) = owner
    }
}

/// The file name of a file stream ID, lower case on Windows, and the <var>folder</var> when the ID has one.
/// The old %Library.FileCharacterStream and FileBinaryStream encode folder and name in their ID: those are
/// opened. Runs in the analysed namespace.
ClassMethod FileName(id As %String, class As %String, oid As %List, Output folder As %String) As %String [ Private ]
{
    Set folder = "", path = id
    If $extract(class, 1, $length("%Library.File")) = "%Library.File" {
        Try {
            Set stream = $classmethod(class, "%Open", oid)
            Set:$isobject(stream) path = stream.Filename
        } Catch {
        }
    }
    Set name = $piece(path, "/", $length(path, "/")), name = $piece(name, "\", $length(name, "\"))
    Set:$length(name)<$length(path) folder = $extract(path, 1, $length(path) - $length(name))
    Quit $select($zversion(1)=2: $zconvert(name, "L"), 1: name)
}

/// Message headers whose body is a stream: a global stream saved on its own, so in ^CacheStream, or a
/// file stream. Runs in the analysed namespace.
ClassMethod HeaderStreams(namespace As %String) [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Do ..StreamKinds(.kinds)
    // %EXACT: DISTINCT returns the SQLUPPER form otherwise
    Set rs = ..Exec("SELECT DISTINCT %EXACT(MessageBodyClassName) AS ClassName FROM Ens.MessageHeader")
    While ..Fetch(rs) {
        Set class = rs.ClassName
        If (class'="") && (($get(kinds(class))="global") || ($get(kinds(class))="file")) {
            Set classes(class) = kinds(class)
        }
    }
    Set class = ""
    For {
        Set class = $order(classes(class), 1, kind)
        Quit:class=""
        Set rs = ..Exec("SELECT MessageBodyId FROM Ens.MessageHeader WHERE MessageBodyClassName = ?", class)
        While ..Fetch(rs) {
            Set id = rs.MessageBodyId
            Continue:id=""
            If kind = "global" {
                Set ^||bh.r("raw", namespace, ..#SHARED, id) = ""
            } Else {
                Set name = ..FileName(id, class, $listbuild(id, class), .folder)
                Set:name'="" ^||bh.r("file", name) = ""
            }
        }
    }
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
