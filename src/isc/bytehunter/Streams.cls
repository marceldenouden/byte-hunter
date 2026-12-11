/// What is in ^CacheStream, where IRIS keeps standalone global streams. No single class owns it:
/// it holds the streams of persistent properties typed %Stream.Object (Ens.StreamContainer and the
/// generic messages of interoperability, for example), of classes whose storage names it as their
/// stream location, and streams saved on their own.
/// <p>Reads the live global, not a snapshot, and only the header of each stream, with the size
/// before compression: ^CacheStream(id) = "chunks,size[,compressed]" (%Stream.GlobalCharacter,
/// %Stream.GlobalBinary), or ^CacheStream(id) = chunks and ^CacheStream(id, 0) = size (the
/// %Library.Global*Stream classes and %Stream.Gbl*Compress).
/// <example>
/// do ##class(isc.bytehunter.Report).Streams("USER")
/// </example>
Class isc.bytehunter.Streams
{

Parameter GLOBAL = "CacheStream";

/// Stop counting after this many seconds; the totals are then lower bounds
Parameter TIMEOUT = 20;

/// Number of largest streams returned
Parameter LARGEST = 20;

/// Property types that hold a reference to a stream stored elsewhere, rather than embedding the
/// stream in the class's own stream global
Parameter REFERENCETYPES = "'%Stream.Object','%Library.AbstractStream'";

/// The streams in the ^CacheStream that <var>namespace</var> sees, and the classes in the
/// namespaces using the same database that can store streams there.
/// <b>complete</b> is false when counting stopped at <var>timeout</var>.
ClassMethod Shared(namespace As %String, timeout As %Integer = {..#TIMEOUT}) As %DynamicObject
{
    Set ns = $zconvert(namespace, "U"), global = ..#GLOBAL
    Set result = {"namespace": (ns), "global": (global), "database": "", "sharedWith": [], "complete": true,
        "streams": 0, "sizeMB": 0, "unknownSize": 0, "largest": [], "classes": []}
    Do ##class(isc.bytehunter.collect.Databases).Directories(, .names)
    Set key = ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(##class(isc.bytehunter.collect.Namespaces).Resolve(ns, global))
    Set result.database = $get(names(key), key)

    // through the namespace, so subscript level mappings are followed
    Set deadline = $zhorolog + timeout, timedOut = 0, count = 0, bytes = 0, unknown = 0, kept = 0, id = ""
    For {
        Set header = ""
        Set id = $order(^|ns|CacheStream(id), 1, header)
        Quit:id=""
        Set count = count + 1
        Set length = $piece(header, ",", 2)
        // %Library.Global*Stream and %Stream.Gbl*Compress keep only the chunk count in the top node
        Set:length="" length = $get(^|ns|CacheStream(id, 0))
        If length'?1.N {
            Set unknown = unknown + 1
        } Else {
            Set bytes = bytes + length
            // keep the largest streams only
            Set largest(-length, id) = $piece(header, ","), kept = kept + 1
            If kept > ..#LARGEST {
                Set smallest = $order(largest(""), -1)
                Kill largest(smallest, $order(largest(smallest, ""), -1))
                Set kept = kept - 1
            }
        }
        If (count # 10000 = 0) && ($zhorolog > deadline) {
            Set timedOut = 1
            Quit
        }
    }
    Do result.%Set("complete", 'timedOut, "boolean")
    Set result.streams = count, result.sizeMB = bytes / 1048576, result.unknownSize = unknown
    Set length = ""
    For {
        Set length = $order(largest(length))
        Quit:length=""
        Set id = ""
        For {
            Set id = $order(largest(length, id), 1, chunks)
            Quit:id=""
            Do result.largest.%Push({"id": (id), "sizeMB": (-length / 1048576), "chunks": (+chunks)})
        }
    }

    // classes in every namespace that keeps ^CacheStream in this database
    Do ##class(isc.bytehunter.collect.Namespaces).List(.namespaces)
    Set other = ""
    For {
        Set other = $order(namespaces(other))
        Quit:other=""
        If ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(##class(isc.bytehunter.collect.Namespaces).Resolve(other, global))'=key {
            Continue
        }
        Do:other'=ns result.sharedWith.%Push(other)
        Do ..Classes(other, .classes)
    }
    Set name = ""
    For {
        Set name = $order(classes(name))
        Quit:name=""
        Set key = ""
        For {
            Set key = $order(classes(name, key), 1, info)
            Quit:key=""
            Set seenIn = [], ptr = 0
            While $listnext($list(info, 2), ptr, where) {
                Do seenIn.%Push(where)
            }
            Do result.classes.%Push({"className": (name), "property": ($list(key, 2)), "kind": ($list(key, 1)), "subclasses": ($list(info, 1)), "namespaces": (seenIn)})
        }
    }
    Quit result
}

/// classes(class, $lb(kind, property)) = $lb(subclasses, namespaces) for the persistent and serial
/// classes compiled in <var>namespace</var> that can store streams in ^CacheStream. kind
/// "reference": a property typed %Stream.Object, listed under the class that defines it;
/// "location": the class's storage names ^CacheStream as its stream location (property "").
ClassMethod Classes(namespace As %String, ByRef classes) [ Private ]
{
    Try {
        // only this class and % classes from here on: byte-hunter is usually not installed there
        New $Namespace
        Set $Namespace = namespace
        Set rs = ..Exec("SELECT p.Origin, p.Name, COUNT(*) As Classes FROM %Dictionary.CompiledProperty p"
            _ " JOIN %Dictionary.CompiledClass c ON c.ID = p.parent"
            _ " WHERE p.Type IN ("_..#REFERENCETYPES_") AND c.ClassType IN ('persistent', 'serial')"
            _ " GROUP BY p.Origin, p.Name")
        While rs.%Next() {
            Do ..AddClass(.classes, rs.Origin, rs.Name, "reference", rs.Classes - 1, namespace)
        }
        Set rs = ..Exec("SELECT s.parent FROM %Dictionary.CompiledStorage s WHERE s.StreamLocation = '^"_..#GLOBAL_"'")
        While rs.%Next() {
            Do ..AddClass(.classes, rs.parent, "", "location", 0, namespace)
        }
    } Catch {
        // no access to the namespace: its classes are not listed
    }
}

/// Keyed on $lb(kind, property): the property is "" for a stream location
ClassMethod AddClass(ByRef classes, class As %String, property As %String, kind As %String, subclasses As %Integer, namespace As %String) [ Private ]
{
    Set key = $listbuild(kind, property)
    Set info = $get(classes(class, key), $listbuild(subclasses, ""))
    Set $list(info, 2) = $list(info, 2) _ $listbuild(namespace)
    Set classes(class, key) = info
}

/// Dynamic SQL without privilege checks, usable in a namespace without byte-hunter
ClassMethod Exec(sql As %String) As %SQL.StatementResult [ Private ]
{
    Set statement = ##class(%SQL.Statement).%New()
    $$$ThrowOnError(statement.%Prepare(sql, 0))
    Set rs = statement.%Execute()
    If rs.%SQLCODE < 0 {
        $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
    }
    Quit rs
}

}
