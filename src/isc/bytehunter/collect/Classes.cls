/// Maps globals back to the persistent classes that store data in them
Class isc.bytehunter.collect.Classes
{

/// Returns owners(global) = $lb(className, classCount) for all globals referenced by
/// compiled storage definitions in <var>namespace</var>. When several classes share a
/// global (subclasses in one extent) the class closest to the root of the hierarchy is used.
/// <p>Also returns objects(class) = $lb(count, method) for the classes that own a data global:
/// method "exact" counts the bitmap extent index, "ids" is the last ID handed out by the
/// ID counter (deleted objects are not subtracted). Classes without either are left out.
/// <p>And counters(location) = $lb(kind, className, value) for the ID counters (kind "id") and
/// stream counters ("stream") that have handed out at least one ID, including ^CacheStream, and the counter of
/// DICOM data keys ("dicom", ^EnsDICOM.Data).
ClassMethod Collect(namespace As %String, Output owners, Output objects, Output counters) As %Status
{
    Kill owners, objects, counters
    Set sc = $$$OK
    Try {
        // only call methods of this class and % classes after switching:
        // byte-hunter is usually not installed in the namespace being analysed
        New $Namespace
        Set $Namespace = namespace

        // ExtentLocation only exists in newer versions
        Set extent = ##class(%Dictionary.CompiledProperty).%ExistsId("%Dictionary.CompiledStorage||ExtentLocation")
        Set sql = "SELECT s.parent As ClassName, c.PrimarySuper, s.DataLocation, s.IdLocation, s.IndexLocation, s.StreamLocation, s.CounterLocation"
            _ $select(extent: ", s.ExtentLocation", 1: "")
            _ " FROM %Dictionary.CompiledStorage s JOIN %Dictionary.CompiledClass c ON c.ID = s.parent"
        Set rs = ..Exec(sql)
        Set columns = $listbuild("DataLocation", "IdLocation", "IndexLocation", "StreamLocation", "CounterLocation") _ $select(extent: $listbuild("ExtentLocation"), 1: "")
        While rs.%Next() {
            Set depth(rs.ClassName) = $length(rs.PrimarySuper, "~")
            Set storage(rs.ClassName) = $listbuild(..GlobalName(rs.DataLocation), rs.IdLocation, rs.IndexLocation)
            Do ..AddCounter(.counter, rs.IdLocation, "id", rs.ClassName, .depth)
            Do ..AddCounter(.counter, rs.StreamLocation, "stream", rs.ClassName, .depth)
            Set ptr = 0
            While $listnext(columns, ptr, column) {
                Do ..Add(.found, ..GlobalName(rs.%Get(column)), rs.ClassName)
            }
        }

        // indices stored in their own global (extent sets, explicit Location)
        Set rs = ..Exec("SELECT parent, Name, Location FROM %Dictionary.CompiledStorageIndex WHERE Location IS NOT NULL")
        While rs.%Next() {
            Do ..Add(.found, ..GlobalName(rs.Location), $piece(rs.parent, "||"))
            Set indexLocation($piece(rs.parent, "||"), rs.Name) = rs.Location
        }

        // bitmap extent indices, one bit per object
        Set rs = ..Exec("SELECT parent, Name FROM %Dictionary.CompiledIndex WHERE Extent = 1 AND Type = 'bitmap'")
        While rs.%Next() {
            Set bitmapExtent(rs.parent) = rs.Name
        }

        // classes using SQL storage maps
        Set rs = ..Exec("SELECT parent, _Global As GlobalRef FROM %Dictionary.CompiledStorageSQLMap WHERE _Global IS NOT NULL")
        While rs.%Next() {
            Do ..Add(.found, ..GlobalName(rs.GlobalRef), $piece(rs.parent, "||"))
        }

        Set global = ""
        For {
            Set global = $order(found(global))
            Quit:global=""
            Set root = "", count = 0, class = ""
            For {
                Set class = $order(found(global, class))
                Quit:class=""
                Set count = count + 1
                If (root = "") || ($get(depth(class), 99) < $get(depth(root), 99)) {
                    Set root = class
                }
            }
            Set owners(global) = $listbuild(root, count)
        }

        // object counts for the extent roots: the classes that own their data global
        Set class = ""
        For {
            Set class = $order(storage(class), 1, info)
            Quit:class=""
            Set dataGlobal = $list(info, 1)
            If (dataGlobal="") || ($listget($get(owners(dataGlobal)), 1)'=class) {
                Continue
            }
            Set bitmap = ""
            If $data(bitmapExtent(class), name) {
                Set bitmap = $get(indexLocation(class, name))
                If (bitmap = "") && (..GlobalName($list(info, 3)) '= "") {
                    Set bitmap = $name(@$list(info, 3)@(name))
                }
            }
            Set count = ..CountObjects(bitmap, $select(..GlobalName($list(info, 2))'="": $list(info, 2), 1: ""))
            Set:count'="" objects(class) = count
        }

        // standalone global streams count in ^CacheStream, which no class owns
        Do ..AddCounter(.counter, "^CacheStream", "stream", "", .depth)
        // the keys of DICOM data objects (see orphans.Interop, DICOMDATA)
        Do ..AddCounter(.counter, "^EnsDICOM.Data", "dicom", "", .depth)
        Set location = ""
        For {
            Set location = $order(counter(location), 1, info)
            Quit:location=""
            Set value = ..CounterValue(location)
            Set:value>0 counters(location) = $listbuild($list(info, 1), $list(info, 2), value)
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

/// Dynamic SQL without privilege checks. Runs in the analysed namespace, where other
/// byte-hunter classes are not available, so it cannot use isc.bytehunter.SQL.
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

/// counter(location) = $lb(kind, class): subclasses share the counter of their extent, so the class
/// closest to the root of the hierarchy is kept. Shared stream globals get no class.
ClassMethod AddCounter(ByRef counter, location As %String, kind As %String, class As %String, ByRef depth) [ Private ]
{
    Set global = ..GlobalName(location)
    // byte-hunter's own tables move with every scan and are never orphans
    Quit:(global="")||($extract(class, 1, 15)="isc.bytehunter.")
    Set:..IsSharedStream(global) class = ""
    If (class '= "") && $data(counter(location), info) {
        Set current = $list(info, 2)
        If (current="") || ($get(depth(current), 99) <= $get(depth(class), 99)) {
            Quit
        }
    }
    Set counter(location) = $listbuild(kind, class)
}

/// The counter's last ID handed out, "" when there is none or the database cannot be read
ClassMethod CounterValue(location As %String) As %String [ Private ]
{
    Try {
        Set value = $get(@location)
    } Catch {
        Set value = ""
    }
    Quit $select(value?1.N: +value, 1: "")
}

/// $lb(count, "exact") from a bitmap extent index, else $lb(lastId, "ids") from the ID counter
ClassMethod CountObjects(bitmapLocation As %String, idLocation As %String) As %List [ Private ]
{
    Try {
        If bitmapLocation '= "" {
            Set count = 0, chunk = ""
            For {
                Set chunk = $order(@bitmapLocation@(chunk), 1, bits)
                Quit:chunk=""
                Set count = count + $bitcount(bits, 1)
            }
            Return $listbuild(count, "exact")
        }
        // custom IdKey classes never set the counter
        If idLocation '= "" {
            Set last = $get(@idLocation)
            Return:last?1.N $listbuild(+last, "ids")
        }
    } Catch {
        // no access to the database holding the global
    }
    Quit ""
}

/// Globals holding the streams of many classes: standalone global streams (%Stream.GlobalCharacter,
/// %Stream.GlobalBinary) go to ^CacheStream by default, so a class whose storage names it as its
/// stream location (such as %Net.MIMESerialPart) is only one of its users, often a minor one
Parameter SHAREDSTREAMS = ",CacheStream,";

ClassMethod IsSharedStream(global As %String) As %Boolean
{
    Quit ..#SHAREDSTREAMS[(","_global_",")
}

ClassMethod Add(ByRef found, global As %String, class As %String) [ Private ]
{
    // no owner, so the space is not counted for that one class
    If (global'="") && '..IsSharedStream(global) {
        Set found(global, class) = ""
    }
}

/// Global name from a storage location such as ^Pkg.ClsD or ^Pkg.ClsD("sub").
/// Returns "" for process private globals, extended references and {%%PARENT} locations.
ClassMethod GlobalName(location As %String) As %String
{
    Quit:$extract(location)'="^" ""
    Set name = $piece($extract(location, 2, *), "(")
    Quit:name'?1(1A,1"%").(1AN,1".") ""
    Quit name
}

}
