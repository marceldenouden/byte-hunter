/// Pending changes in ^OBJ.DSTIME, the change log of IRIS BI (DeepSee). A class with
/// DSTIME = "AUTO" records every insert, update and delete as
/// ^OBJ.DSTIME(class, version, id) = action (1 insert, 0 update, 2 delete). Building or
/// synchronising a cube based on the class processes the entries and removes them, so the
/// entries of a class that no cube uses, or whose cube is never synchronised, stay forever.
/// <p>Reads the live global, not a snapshot.
/// <example>
/// do ##class(isc.bytehunter.Report).DSTime("USER")
/// </example>
Class isc.bytehunter.DSTime
{

/// Stop counting after this many seconds; the counts are then lower bounds
Parameter TIMEOUT = 20;

/// Pending changes per class in the ^OBJ.DSTIME that <var>namespace</var> sees, largest first.
/// For each class: the database its entries are in, whether the class still exists, and the cubes
/// based on it in the namespaces that keep ^OBJ.DSTIME in that same database.
/// <b>complete</b> is false when counting stopped at <var>timeout</var>.
ClassMethod Pending(namespace As %String, timeout As %Integer = {..#TIMEOUT}) As %DynamicObject
{
    Set namespace = $zconvert(namespace, "U")
    Set result = {"namespace": (namespace), "databases": [], "complete": true, "total": 0, "sharedWith": [], "classes": []}
    Do ##class(isc.bytehunter.collect.Databases).Directories(.dirs, .names)

    // where every namespace keeps ^OBJ.DSTIME: seen(namespace, directory key)
    Do ##class(isc.bytehunter.collect.Namespaces).List(.namespaces)
    Set ns = ""
    For {
        Set ns = $order(namespaces(ns))
        Quit:ns=""
        Do ..Locations(ns, .dirs, .seen)
    }
    Set defaultKey = ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(##class(isc.bytehunter.collect.Namespaces).Resolve(namespace, "OBJ.DSTIME"))
    Set key = ""
    For {
        Set key = $order(seen(namespace, key))
        Quit:key=""
        Do result.databases.%Push($get(names(key), key))
    }

    // the namespaces that share one of those databases, and the cubes in them
    Set ns = ""
    For {
        Set ns = $order(namespaces(ns))
        Quit:ns=""
        Set shares = 0, key = ""
        For {
            Set key = $order(seen(namespace, key))
            Quit:key=""
            Set:$data(seen(ns, key)) shares = 1
        }
        Continue:'shares
        Do:ns'=namespace result.sharedWith.%Push(ns)
        Set error = ..Cubes(ns, .cubes)
    }

    // through the namespace, so subscript level mappings are followed
    Set deadline = $zhorolog + timeout, timedOut = 0, total = 0
    Set class = ""
    For {
        Set class = $order(^|namespace|OBJ.DSTIME(class))
        If (class="") || timedOut {
            Quit
        }
        Kill actions
        Set count = 0, version = ""
        For {
            Set version = $order(^|namespace|OBJ.DSTIME(class, version))
            If (version="") || timedOut {
                Quit
            }
            Set id = ""
            For {
                Set id = $order(^|namespace|OBJ.DSTIME(class, version, id), 1, action)
                Quit:id=""
                Set count = count + 1, actions(+action) = $get(actions(+action)) + 1
                If (count # 10000 = 0) && ($zhorolog > deadline) {
                    Set timedOut = 1
                    Quit
                }
            }
        }
        Set total = total + count
        Set rows(-count, class) = $listbuild(count, +$get(actions(1)), +$get(actions(0)), +$get(actions(2)), ..ClassLocation(namespace, class, defaultKey, .seen))
    }
    Do result.%Set("complete", 'timedOut, "boolean")
    Set result.total = total

    Set sortKey = ""
    For {
        Set sortKey = $order(rows(sortKey))
        Quit:sortKey=""
        Set class = ""
        For {
            Set class = $order(rows(sortKey, class), 1, row)
            Quit:class=""
            // cubes and class definitions of the namespaces that keep this class's entries in the same database
            Set key = $list(row, 5), classCubes = [], sharing = "", ns = ""
            For {
                Set ns = $order(namespaces(ns))
                Quit:ns=""
                // "" when the entries are on another server
                If (key="") || '$data(seen(ns, key)) {
                    Continue
                }
                Set sharing = sharing _ $listbuild(ns)
                Set cube = ""
                For {
                    Set cube = $order(cubes(class, ns, cube))
                    Quit:cube=""
                    Do classCubes.%Push({"namespace": (ns), "cube": (cube)})
                }
            }
            Set item = {
                "className": (class),
                "database": ($select(key="": "", 1: $get(names(key), key))),
                "pending": ($list(row, 1)),
                "inserts": ($list(row, 2)),
                "updates": ($list(row, 3)),
                "deletes": ($list(row, 4)),
                "share": ($select(total: $list(row, 1) / total, 1: 0)),
                "cubes": (classCubes)
            }
            Do item.%Set("classExists", ..ClassExists(class, sharing), "boolean")
            Do result.classes.%Push(item)
        }
    }
    Quit result
}

/// seen(namespace, directory key) for every database the namespace keeps ^OBJ.DSTIME in: where the
/// global resolves, plus the databases of subscript level mappings (GetGlobalDest ignores those)
ClassMethod Locations(namespace As %String, ByRef dirs, ByRef seen)
{
    Set dest = ##class(isc.bytehunter.collect.Namespaces).Resolve(namespace, "OBJ.DSTIME")
    Set:dest'="" seen(namespace, ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(dest)) = ""
    Quit:$$$ISERR(##class(isc.bytehunter.collect.Namespaces).Configuration(namespace, .roles, .slm))
    Set db = ""
    For {
        Set db = $order(slm("OBJ.DSTIME", db))
        Quit:db=""
        Set:$data(dirs(db)) seen(namespace, ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(dirs(db))) = ""
    }
}

/// Directory key of the database the entries of <var>class</var> are in, as <var>namespace</var>
/// sees them: a subscript mapped database that holds the class, else where the global resolves
ClassMethod ClassLocation(namespace As %String, class As %String, defaultKey As %String, ByRef seen) As %String [ Private ]
{
    Set key = ""
    For {
        Set key = $order(seen(namespace, key))
        Quit:key=""
        Continue:key=defaultKey
        // the key is a directory, usable as implied namespace
        Set ref = "^^" _ key
        Return:$data(^|ref|OBJ.DSTIME(class)) key
    }
    Quit defaultKey
}

/// The class is compiled in at least one of <var>namespaces</var> ($list)
ClassMethod ClassExists(class As %String, namespaces As %List) As %Boolean
{
    Set ptr = 0
    While $listnext(namespaces, ptr, ns) {
        Return:$data(^|ns|oddCOM(class)) 1
    }
    Quit 0
}

/// cubes(sourceClass, namespace, cube) = "" for the cubes defined in <var>namespace</var>. Returns why
/// they could not be read, "" when they could (a namespace without BI has none).
ClassMethod Cubes(namespace As %String, ByRef cubes) As %String
{
    Set error = ""
    Try {
        // only % classes from here on: byte-hunter is usually not installed in that namespace
        New $Namespace
        Set $Namespace = namespace
        Do ##class(%DeepSee.Utils).%GetCubeList(.list, "cubes")
        Set key = ""
        For {
            Set key = $order(list(key), 1, info)
            Quit:key=""
            Set source = ##class(%DeepSee.Utils).%GetSourceClass($list(info, 1))
            Set:source'="" cubes(source, namespace, $list(info, 1)) = ""
        }
    } Catch ex {
        // no access to the namespace, for example
        Set error = $system.Status.GetOneErrorText(ex.AsStatus())
    }
    Quit error
}

}
