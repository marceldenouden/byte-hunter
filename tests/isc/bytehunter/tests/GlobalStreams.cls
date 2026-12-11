/// The global-streams analyzer, on an interop namespace with streams whose fate is known. The counter
/// history says which streams existed 40 days ago; the minimum age is 31 days.
/// <ul>
/// <li>BHStr.Doc 1: an embedded stream, a %Stream.Object, a list, an array and a serial object with a
/// stream, all referenced. BHStr.Sub 1 adds a stream field of its own.</li>
/// <li>BHStr.Doc 2: the same, then its data node killed: its 4 streams in ^BHStr.DocS and 1 in
/// ^BHStr.SerS are orphans. BHStr.Doc 4 later: too young to tell.</li>
/// <li>^CacheStream: a stream saved on its own, and one copied into ^BHStr.DocS by assigning it to a
/// property, are orphans; one saved later is too young. Referenced: an Ens.StreamContainer's stream and
/// a stream that is a message body.</li>
/// <li>BHStr.Body (an Ens.Request with a stream): one with a header, one without. The stream of the
/// orphan body is held only by it.</li>
/// <li>BHStr.Bundle: serial objects BHStr.Item in a list, an array and a property, each with a stream, a
/// serial BHStr.Inner and a list of them, whose streams are in ^BHStr.InnerS and ^BHStr.Placed (a LOCATION)
/// (the shape of HS.Message.IHE.XDSb messages, whose documents are a list of serial objects). Bundle 1 is
/// referenced; bundle 2's data is killed: its 3 streams in ^BHStr.ItemS, 3 in ^BHStr.InnerS and 2 in
/// ^BHStr.Placed are orphans.</li>
/// <li>BHStr.OddDoc: an array of serial objects inside a serial object, which is not read: its stream
/// global ^BHStr.OddInnerS is not judged, and the scan says so.</li>
/// <li>BHStr.Broken (TestFetchFails, a scan of its own): its first row is damaged, its second refers to a
/// stream.</li>
/// </ul>
Class isc.bytehunter.tests.GlobalStreams Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHSTRM";

Parameter DATADB = "BHSTRMDATA";

Property ScanId As %String;

/// IDs by role
Property Ids As %String [ MultiDimensional ];

Property Before As %String;

Method OnBeforeAllTests() As %Status
{
    Set sc = $$$OK
    Try {
        $$$ThrowOnError(..CreateNamespace())
        $$$ThrowOnError(..CreateData())
        Set db = ..#DATADB, time = $zdatetime($horolog - 40, 3), location = ""
        For {
            Set location = $order(..Ids("counter", location), 1, value)
            Quit:location=""
            &sql(INSERT INTO isc_bytehunter_data.CounterHistory (Database, Location, Kind, ReadAt, Value) VALUES (:db, :location, 'stream', :time, :value))
            $$$ThrowOnError($select(SQLCODE=0: $$$OK, 1: $$$ERROR($$$SQLError, SQLCODE, $get(%msg))))
        }
        // too young to tell: saved by another process, as a stream saved later would be. Stream IDs come
        // from $sequence, which reserves a range per process: this one may still hold some.
        Kill ^IRIS.Temp.BHUnit("young")
        Job ..Young(..#NAMESPACE)::10
        For i = 1:1:100 {
            Quit:$data(^IRIS.Temp.BHUnit("young"))
            Hang 0.1
        }
        Set ..Ids("young") = $get(^IRIS.Temp.BHUnit("young"))
        Kill ^IRIS.Temp.BHUnit("young")
        $$$ThrowOnError($select(..Ids("young")'="": $$$OK, 1: $$$ERROR($$$GeneralError, "young streams not saved")))
        Set ..Before = ..Checksum()
        Set sc = ##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "analyzers": ["interop", "global-streams"], "wait": 1})
        Set ..ScanId = id
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

Method OnAfterAllTests() As %Status
{
    Do:..ScanId'="" ##class(isc.bytehunter.data.OrphanScan).%DeleteId(..ScanId)
    Set db = ..#DATADB
    &sql(DELETE FROM isc_bytehunter_data.CounterHistory WHERE Database = :db)
    Quit ..DropNamespace()
}

Method TestScanCompleted()
{
    Set scan = ##class(isc.bytehunter.API).GetOrphanScan(..ScanId)
    Do $$$AssertEquals(scan.status, "completed", "scan completed: "_scan.message)
    // all but the one whose references cannot be read
    Set message = scan.message
    Do $$$AssertTrue(message [ "not judged: ^BHStr.OddInnerS in ", message)
    Do $$$AssertTrue(message [ "an array of serial objects in serial class BHStr.Odd", message)
    Do $$$AssertEquals($length(message, " in "_..#DATADB), 2, "only that one: "_message)
}

/// Reading the references fails at a damaged row, before a row that refers to a stream: the stream globals
/// that query reads are not judged, rather than what it did not get to taken for orphans
Method TestFetchFails()
{
    Do ..Broken(..#NAMESPACE)
    Set db = ..#DATADB, time = $zdatetime($horolog - 40, 3), value = $get(^|..#NAMESPACE|BHStr.BrokenS)
    &sql(INSERT INTO isc_bytehunter_data.CounterHistory (Database, Location, Kind, ReadAt, Value) VALUES (:db, '^BHStr.BrokenS', 'stream', :time, :value))
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "analyzers": ["global-streams"], "wait": 1}))
    Set message = ##class(isc.bytehunter.API).GetOrphanScan(id).message
    Do $$$AssertTrue(message [ "^BHStr.BrokenS in "_..#DATADB_" (the references of BHStr.Broken: ", message)
    Set found = 0, iter = ##class(isc.bytehunter.API).GetOrphanFindings(id, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Set:finding.target="^BHStr.BrokenS" found = 1
    }
    Do $$$AssertNotTrue(found, "no finding for ^BHStr.BrokenS")
    Do ##class(isc.bytehunter.data.OrphanScan).%DeleteId(id)
    Kill ^|..#NAMESPACE|BHStr.BrokenD, ^|..#NAMESPACE|BHStr.BrokenS
}

/// Streams in serial objects, in lists and arrays of them, at any depth: the referenced ones are kept (see
/// TestReferenced), those of the killed bundle are orphans
Method TestSerialCollections()
{
    For location = "^BHStr.ItemS", "^BHStr.InnerS", "^BHStr.Placed" {
        Set finding = ..Finding("unreferenced-stream", location)
        Do $$$AssertTrue($isobject(finding), "finding for "_location)
        Continue:'$isobject(finding)
        Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Ids("bundle2", location), location_": bundle 2's streams")
    }
    Do $$$AssertNotTrue($isobject(..Finding("unreferenced-stream", "^BHStr.OddInnerS")), "^BHStr.OddInnerS not judged")
}

/// The streams of the killed BHStr.Doc 2, in the class's own stream global: one extent writes there
Method TestClassStreams()
{
    Set finding = ..Finding("unreferenced-stream", "^BHStr.DocS")
    Do $$$AssertTrue($isobject(finding), "finding for ^BHStr.DocS")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.confidence, "high")
    Do $$$AssertEquals(finding.database, ..#DATADB)
    Do $$$AssertEquals(finding.orphans, 4, "embedded, reference, list and array stream of Doc 2:")
    Do $$$AssertEquals(finding.unproven, 1, "Doc 4's stream is too young")
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Ids("doc2"))
    Do $$$AssertEquals(finding.bytes, ..Bytes("^BHStr.DocS", ..Ids("doc2")), "stored length of the streams")
    Do $$$AssertTrue(finding.notes [ "BHStr.Doc", finding.notes)
    Do $$$AssertTrue(finding.ageProof [ "counter history", finding.ageProof)
}

/// The stream of Doc 2's serial object, in the serial class's stream global
Method TestSerialStreams()
{
    Set finding = ..Finding("unreferenced-stream", "^BHStr.SerS")
    Do $$$AssertTrue($isobject(finding), "finding for ^BHStr.SerS")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 1)
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Ids("serial2"))
}

/// ^CacheStream: shared, so medium. A stream saved on its own, and the original of a copied one.
Method TestSharedStreams()
{
    Set finding = ..Finding("unreferenced-stream", "^CacheStream")
    Do $$$AssertTrue($isobject(finding), "finding for ^CacheStream")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.confidence, "medium")
    Do $$$AssertEquals(finding.orphans, 2)
    Do $$$AssertEquals(finding.unproven, 1)
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Ids("lone")_","_..Ids("copied"))
    Do $$$AssertTrue(finding.notes [ "copied into the class's own stream global", finding.notes)
}

/// The stream only an orphaned message body refers to; the stream of the body with a header is referenced
Method TestOrphanBodyStreams()
{
    Set finding = ..Finding("orphan-body-stream", "^Ens.MessageBodyS")
    Do $$$AssertTrue($isobject(finding), "finding for the stream of the orphan body")
    If $isobject(finding) {
        Do $$$AssertEquals(finding.orphans, 1)
        Do $$$AssertEquals(finding.confidence, "high")
        Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Ids("bodystream", "orphan"))
        Do $$$AssertTrue(finding.notes [ "BHStr.Body (1)", finding.notes)
    }
    Set body = ..Finding("body-without-header", "BHStr.Body")
    Do $$$AssertTrue($isobject(body), "the body itself is an orphan")
    Do:$isobject(body) $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(body.id)), ..Ids("body", "orphan"))
    Do $$$AssertNotTrue($isobject(..Finding("unreferenced-stream", "^Ens.MessageBodyS")), "nothing else in ^Ens.MessageBodyS")
}

/// Referenced streams are never candidates
Method TestReferenced()
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Continue:finding.analyzer'="global-streams"
        Set keys = "," _ ..Join(##class(isc.bytehunter.API).GetCandidates(finding.id, 0)) _ ","
        Set role = ""
        For {
            Set role = $order(..Ids("referenced", role), 1, value)
            Quit:role=""
            Set location = $piece(value, "|"), id = $piece(value, "|", 2)
            Do $$$AssertNotTrue((finding.target = location) && (keys [ (","_id_",")), role_" ("_location_" "_id_") is referenced")
        }
    }
}

Method TestReadOnly()
{
    Do $$$AssertEquals(..Checksum(), ..Before, "the analysed globals are unchanged")
}

Method Finding(kind As %String, target As %String) As %DynamicObject [ Private ]
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Return:(finding.kind=kind)&&(finding.target=target) finding
    }
    Quit ""
}

Method Join(array As %DynamicArray) As %String [ Private ]
{
    Set text = "", iter = array.%GetIterator()
    While iter.%GetNext(, .value) {
        Set text = text _ $select(text="": "", 1: ",") _ value
    }
    Quit text
}

/// Stored length of the streams <var>ids</var> (comma separated) in <var>location</var>
Method Bytes(location As %String, ids As %String) As %Integer [ Private ]
{
    Set ref = "^|""" _ ..#NAMESPACE _ """|" _ $extract(location, 2, *), bytes = 0
    For i = 1:1:$length(ids, ",") {
        Set id = $piece(ids, ",", i), bytes = bytes + $length($get(@ref@(id))), node = $name(@ref@(id))
        For {
            Set node = $query(@node)
            Quit:(node="")||($qsubscript(node, 1)'=id)
            Set bytes = bytes + $length(@node)
        }
    }
    Quit bytes
}

Method Checksum() As %String [ Private ]
{
    Set crc = 0, ns = ..#NAMESPACE
    For global = "BHStr.DocD", "BHStr.DocS", "BHStr.SerS", "CacheStream", "Ens.MessageBodyD", "Ens.MessageBodyS", "Ens.StreamContainerD", "BHStr.BundleD", "BHStr.ItemS", "BHStr.InnerS", "BHStr.Placed" {
        Set ref = "^|""" _ ns _ """|" _ global
        Set crc = $zcrc(crc _ $get(@ref), 7)
        For {
            Set ref = $query(@ref)
            Quit:ref=""
            Set crc = $zcrc(crc _ ref _ $get(@ref), 7)
        }
    }
    Quit crc
}

/// A stream with <var>text</var>, saved on its own (in ^CacheStream)
ClassMethod Lone(text As %String) As %Stream.GlobalCharacter [ Private ]
{
    Set stream = ##class(%Stream.GlobalCharacter).%New()
    Do stream.Write(text)
    $$$ThrowOnError(stream.%Save())
    Quit stream
}

/// A bundle with streams in serial objects at every depth; <var>ids</var>(location) = its stream IDs there
Method NewBundle(text As %String, Output ids) As %Persistent [ Private ]
{
    Kill ids
    Set bundle = $classmethod("BHStr.Bundle", "%New")
    // embedded: its stream, its serial's stream, a stream in a LOCATION in a list of serials
    Do bundle.One.Body.Write(text_" one")
    Do bundle.One.Inner.Data.Write(text_" one inner")
    Set part = $classmethod("BHStr.Inner", "%New")
    Do part.Placed.Write(text_" one part")
    Do bundle.One.Parts.Insert(part)
    // in a list: its stream, its serial's stream, a stream in a list of serials in it
    Set item = $classmethod("BHStr.Item", "%New")
    Do item.Body.Write(text_" item")
    Do item.Inner.Data.Write(text_" item inner")
    Set part = $classmethod("BHStr.Inner", "%New")
    Do part.Data.Write(text_" item part")
    Do item.Parts.Insert(part)
    Do bundle.Items.Insert(item)
    // in an array: its stream, a stream in a LOCATION in a list of serials in it
    Set item = $classmethod("BHStr.Item", "%New")
    Do item.Body.Write(text_" keyed")
    Set part = $classmethod("BHStr.Inner", "%New")
    Do part.Placed.Write(text_" keyed part")
    Do item.Parts.Insert(part)
    Do bundle.Keyed.SetAt(item, "k")
    $$$ThrowOnError(bundle.%Save())
    Set one = bundle.One, listed = bundle.Items.GetAt(1), keyed = bundle.Keyed.GetAt("k")
    Set ids("^BHStr.ItemS") = ..Sort(one.Body.%Id()_","_listed.Body.%Id()_","_keyed.Body.%Id())
    Set ids("^BHStr.InnerS") = ..Sort(one.Inner.Data.%Id()_","_listed.Inner.Data.%Id()_","_listed.Parts.GetAt(1).Data.%Id())
    Set ids("^BHStr.Placed") = ..Sort(one.Parts.GetAt(1).Placed.%Id()_","_keyed.Parts.GetAt(1).Placed.%Id())
    Quit bundle
}

/// A document with all kinds of stream fields
Method NewDoc(class As %String, text As %String) As %Persistent [ Private ]
{
    Set doc = $classmethod(class, "%New")
    Do doc.Emb.Write(text_" embedded")
    Set doc.Ref = ##class(%Stream.GlobalCharacter).%New()
    Do doc.Ref.Write(text_" reference")
    Set many = ##class(%Stream.GlobalCharacter).%New()
    Do many.Write(text_" list")
    Do doc.Many.Insert(many)
    Set element = ##class(%Stream.GlobalBinary).%New()
    Do element.Write(text_" array")
    Do doc.Arr.SetAt(element, "k")
    Do doc.Ser.Att.Write(text_" serial")
    $$$ThrowOnError(doc.%Save())
    Quit doc
}

Method CreateData() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set sc = $$$OK, nl = $char(13, 10)
    Try {
        $$$ThrowOnError(..Compile("BHStr.Ser", "Class BHStr.Ser Extends %SerialObject"_nl_"{"_nl_"Property Att As %Stream.GlobalBinary;"_nl_"}"))
        Set text = "Class BHStr.Doc Extends %Persistent"_nl_"{"_nl
            _ "Property Emb As %Stream.GlobalCharacter;"_nl_"Property Ref As %Stream.Object;"_nl
            _ "Property Many As list Of %Stream.GlobalCharacter;"_nl_"Property Arr As array Of %Stream.GlobalBinary;"_nl
            _ "Property Ser As BHStr.Ser;"_nl_"}"
        $$$ThrowOnError(..Compile("BHStr.Doc", text))
        $$$ThrowOnError(..Compile("BHStr.Sub", "Class BHStr.Sub Extends BHStr.Doc"_nl_"{"_nl_"Property Extra As %Stream.GlobalCharacter;"_nl_"}"))
        $$$ThrowOnError(..Compile("BHStr.Body", "Class BHStr.Body Extends Ens.Request"_nl_"{"_nl_"Property Content As %Stream.GlobalCharacter;"_nl_"}"))
        Set text = "Class BHStr.Inner Extends %SerialObject"_nl_"{"_nl_"Property Data As %Stream.GlobalCharacter;"_nl
            _ "Property Placed As %Stream.GlobalCharacter(LOCATION = ""^BHStr.Placed"");"_nl_"}"
        $$$ThrowOnError(..Compile("BHStr.Inner", text))
        Set text = "Class BHStr.Item Extends %SerialObject"_nl_"{"_nl_"Property Name As %String;"_nl
            _ "Property Body As %Stream.GlobalBinary;"_nl_"Property Inner As BHStr.Inner;"_nl_"Property Parts As list Of BHStr.Inner;"_nl_"}"
        $$$ThrowOnError(..Compile("BHStr.Item", text))
        Set text = "Class BHStr.Bundle Extends %Persistent"_nl_"{"_nl_"Property Items As list Of BHStr.Item;"_nl
            _ "Property Keyed As array Of BHStr.Item;"_nl_"Property One As BHStr.Item;"_nl_"}"
        $$$ThrowOnError(..Compile("BHStr.Bundle", text))
        $$$ThrowOnError(..Compile("BHStr.OddInner", "Class BHStr.OddInner Extends %SerialObject"_nl_"{"_nl_"Property Data As %Stream.GlobalCharacter;"_nl_"}"))
        $$$ThrowOnError(..Compile("BHStr.Odd", "Class BHStr.Odd Extends %SerialObject"_nl_"{"_nl_"Property Map As array Of BHStr.OddInner;"_nl_"}"))
        $$$ThrowOnError(..Compile("BHStr.OddDoc", "Class BHStr.OddDoc Extends %Persistent"_nl_"{"_nl_"Property Odd As BHStr.Odd;"_nl_"}"))
        $$$ThrowOnError(..Compile("BHStr.Broken", "Class BHStr.Broken Extends %Persistent"_nl_"{"_nl_"Property Data As %Stream.GlobalCharacter;"_nl_"}"))

        // referenced
        Set doc = ..NewDoc("BHStr.Doc", "doc 1")
        Set ..Ids("referenced", "embedded") = "^BHStr.DocS|" _ doc.Emb.%Id()
        Set ..Ids("referenced", "list") = "^BHStr.DocS|" _ doc.Many.GetAt(1).%Id()
        Set ..Ids("referenced", "serial") = "^BHStr.SerS|" _ doc.Ser.Att.%Id()
        Set sub = ..NewDoc("BHStr.Sub", "sub 1")
        Do sub.Extra.Write("extra")
        $$$ThrowOnError(sub.%Save())
        Set ..Ids("referenced", "subclass") = "^BHStr.DocS|" _ sub.Extra.%Id()
        Set container = ##class(Ens.StreamContainer).%New(..Lone("container"))
        $$$ThrowOnError(container.%Save())
        Set ..Ids("referenced", "container") = "^CacheStream|" _ container.Stream.%Id()
        Set body = ..Lone("a message body")
        Do ..Header("%Stream.GlobalCharacter", body.%Id(), ..UTC(40))
        Set ..Ids("referenced", "message body") = "^CacheStream|" _ body.%Id()

        // orphans: the streams of a document whose data is gone
        Set doc = ..NewDoc("BHStr.Doc", "doc 2")
        Set ..Ids("doc2") = doc.Emb.%Id() _ "," _ doc.Many.GetAt(1).%Id() _ "," _ doc.Arr.GetAt("k").%Id()
        Set ..Ids("doc2") = ..Sort(..Ids("doc2")), ..Ids("serial2") = doc.Ser.Att.%Id()
        // the %Stream.Object stream was saved in ^BHStr.DocS too
        Set ref = doc.Ref.%Id(), id = doc.%Id()
        Kill doc
        Kill ^BHStr.DocD(id)
        Set ..Ids("doc2") = ..Sort(..Ids("doc2")_","_ref)
        // a stream saved on its own, and one copied by assigning it to a property
        Set ..Ids("lone") = ..Lone("lone").%Id()
        Set copied = ..Lone("copied"), ..Ids("copied") = copied.%Id()
        Set doc = ##class(BHStr.Doc).%New()
        Set doc.Ref = copied
        $$$ThrowOnError(doc.%Save())
        Set ..Ids("referenced", "copy") = "^BHStr.DocS|" _ doc.Ref.%Id()
        Kill doc, copied

        // message bodies with a stream: one with a header, one without
        For role = "referenced", "orphan" {
            Set message = ##class(BHStr.Body).%New()
            Do message.Content.Write("content "_role)
            $$$ThrowOnError(message.%Save())
            Set ..Ids("body", role) = message.%Id(), ..Ids("bodystream", role) = message.Content.%Id()
        }
        Do ..Header("BHStr.Body", ..Ids("body", "referenced"), ..UTC(40))
        Set ..Ids("referenced", "body stream") = "^Ens.MessageBodyS|" _ ..Ids("bodystream", "referenced")

        // streams in serial objects: bundle 1 referenced, bundle 2's data killed
        Do ..NewBundle("bundle 1", .ids)
        Set location = ""
        For {
            Set location = $order(ids(location), 1, list)
            Quit:location=""
            For i = 1:1:$length(list, ",") {
                Set ..Ids("referenced", "bundle "_location_" "_i) = location _ "|" _ $piece(list, ",", i)
            }
        }
        Set bundle = ..NewBundle("bundle 2", .ids), id = bundle.%Id()
        Kill bundle
        Kill ^BHStr.BundleD(id)
        Merge ..Ids("bundle2") = ids
        // the odd one: a stream in an array in a serial object
        Set odd = $classmethod("BHStr.OddDoc", "%New"), inner = $classmethod("BHStr.OddInner", "%New")
        Do inner.Data.Write("odd")
        Do odd.Odd.Map.SetAt(inner, "k")
        $$$ThrowOnError(odd.%Save())
        Kill odd, inner

        // the counters now, recorded as 40 days ago below: everything so far existed then
        For location = "^BHStr.DocS", "^BHStr.SerS", "^CacheStream", "^Ens.MessageBodyD", "^BHStr.ItemS", "^BHStr.InnerS", "^BHStr.Placed", "^BHStr.OddInnerS" {
            Set ..Ids("counter", location) = $get(@location)
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

/// Two BHStr.Broken rows with a stream each, the first then damaged (its data node no list)
ClassMethod Broken(namespace As %String) [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    For i = 1, 2 {
        Set broken = $classmethod("BHStr.Broken", "%New")
        Do broken.Data.Write("broken "_i)
        $$$ThrowOnError(broken.%Save())
        Set:i=1 damaged = broken.%Id()
    }
    Set ^BHStr.BrokenD(damaged) = "not a list"
}

/// In a job: a document whose data is then killed, and a stream saved on its own
ClassMethod Young(namespace As %String)
{
    New $Namespace
    Set $Namespace = namespace
    Set doc = $classmethod("BHStr.Doc", "%New")
    Do doc.Emb.Write("young")
    Do doc.%Save()
    Set id = doc.%Id(), stream = doc.Emb.%Id()
    Kill doc
    Kill ^BHStr.DocD(id)
    Set ^IRIS.Temp.BHUnit("young") = stream _ "," _ ..Lone("young").%Id()
}

/// <var>ids</var> (comma separated) in ascending order
ClassMethod Sort(ids As %String) As %String [ Private ]
{
    For i = 1:1:$length(ids, ",") {
        Set sorted(+$piece(ids, ",", i)) = ""
    }
    Set (id, list) = ""
    For {
        Set id = $order(sorted(id))
        Quit:id=""
        Set list = list _ $select(list="": "", 1: ",") _ id
    }
    Quit list
}

ClassMethod Compile(class As %String, text As %String) As %Status [ Private ]
{
    Set sc = ##class(%Compiler.UDL.TextServices).SetTextFromString(, class_".cls", text)
    Quit:$$$ISERR(sc) sc
    Quit $system.OBJ.Compile(class, "ck-d")
}

Method Header(class As %String, bodyId As %String, time As %String) As %String [ Private ]
{
    Set header = ##class(Ens.MessageHeader).%New()
    Set header.MessageBodyClassName = class
    Set header.MessageBodyId = bodyId
    Set header.SessionId = 1
    Set header.SourceConfigName = "BHUnit", header.TargetConfigName = "BHUnit"
    Set header.TimeCreated = time
    $$$ThrowOnError(header.%Save())
    Quit header.%Id()
}

ClassMethod UTC(days As %Integer) As %String [ Private ]
{
    Set now = $ztimestamp
    Quit $zdatetime(($piece(now, ",") - days) _ "," _ ($piece(now, ",", 2) \ 1), 3)
}

Method CreateNamespace() As %Status [ Private ]
{
    Do ..DropNamespace()
    New $Namespace
    Set $Namespace = "%SYS"
    Set sc = $$$OK
    Try {
        Set dir = ##class(%File).NormalizeDirectory($zconvert(..#DATADB, "L"), $system.Util.ManagerDirectory())
        $$$ThrowOnError(##class(%File).CreateDirectoryChain(dir) || $$$ERROR($$$GeneralError, "Cannot create "_dir))
        $$$ThrowOnError(##class(SYS.Database).CreateDatabase(dir))
        Kill props
        Set props("Directory") = dir
        $$$ThrowOnError(##class(Config.Databases).Create(..#DATADB, .props))
        Kill props
        Set props("Globals") = ..#DATADB
        Set props("Routines") = ..#DATADB
        $$$ThrowOnError(##class(Config.Namespaces).Create(..#NAMESPACE, .props))
        $$$ThrowOnError(##class(%EnsembleMgr).EnableNamespace(..#NAMESPACE, 0))
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

Method DropNamespace() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = "%SYS"
    Do:##class(Config.Namespaces).Exists(..#NAMESPACE) ##class(Config.Namespaces).Delete(..#NAMESPACE)
    // enabling interoperability registers the namespace; deleting it does not unregister it
    Kill ^%SYS("Ensemble", "InstalledNamespace", ..#NAMESPACE)
    If ##class(Config.Databases).Get(..#DATADB, .props) {
        Set dir = props("Directory")
        Do ##class(Config.Databases).Delete(..#DATADB)
        Do ##class(SYS.Database).DismountDatabase(dir)
        Do ##class(SYS.Database).DeleteDatabase(dir)
        Do ##class(%File).RemoveDirectoryTree(dir)
    }
    Quit $$$OK
}

}
