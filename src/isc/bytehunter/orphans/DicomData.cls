/// Analyzer F: DICOM data no stored object refers to (dicom-data-without-document). DICOM data objects (a DICOM
/// document's CommandSet and MutableDataSet, EnsLib.DICOM.Util.Data) keep their data in ^EnsDICOM.Data(Key), unless
/// AsLocal; a document built in memory and never saved leaves its keys behind. Judged per database that keeps
/// ^EnsDICOM.Data, with the references of every interop namespace that keeps it there.
/// Age: a key at or below the ^EnsDICOM.Data counter (its top node) at the cutoff, from data.CounterHistory (kind
/// "dicom"), existed before then.
/// Size: the stored length of the key's nodes.
Class isc.bytehunter.orphans.DicomData Extends isc.bytehunter.orphans.Analyzer
{

Parameter NAME = "dicom-data";

Parameter DELETABLE = "dicom-data-without-document";

/// Keys per export file when deleting, and at most about this many bytes
Parameter EXPORTBATCH = 1000;

Parameter EXPORTBYTES = 104857600;

/// Where DICOM data objects keep their data, by Key (see the EnsDICOM include, DICOMData)
Parameter DICOMDATA = "^EnsDICOM.Data";

Method Run() As %Status
{
    Set sc = $$$OK
    Try {
        Kill ^||bh.o
        Do ##class(isc.bytehunter.collect.Databases).Directories(, .names)
        Do ..Judge(..Namespaces(), .names)
        Do ..Progress(1, "DICOM data done")
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Kill ^||bh.o
    Quit sc
}

/// DICOM data keys (DICOMDATA) no stored object refers to: the data of DICOM documents built in memory and never
/// saved. Per database that keeps ^EnsDICOM.Data, the references of every interop namespace that keeps it there are
/// read (see DicomKeys); a key at or below the counter's value at the cutoff (data.CounterHistory, kind "dicom") is
/// old.
Method Judge(judge As %String, ByRef names) [ Private ]
{
    $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.all))
    Set ns = ""
    For {
        Set ns = $order(all(ns))
        Quit:ns=""
        If '##class(%EnsembleMgr).IsEnsembleNamespace(ns) {
            Continue
        }
        Set key = ..Key(ns, ..#DICOMDATA)
        Set:key'="" dbs(key, ns) = ""
    }
    Set key = ""
    For {
        Set key = $order(dbs(key))
        Quit:key=""
        Set db = $get(names($piece(key, "|")))
        If (db="") || ##class(isc.bytehunter.collect.Databases).IsSystem(db) {
            Continue
        }
        Set (judged, ns) = ""
        For {
            Set ns = $order(dbs(key, ns))
            Quit:(ns="")||(judged'="")
            Set:(judge="")||((","_judge_",")[(","_ns_",")) judged = ns
        }
        If judged = "" {
            Continue
        }
        Set ref = "^|""^^" _ $piece(key, "|") _ """|" _ $extract(..#DICOMDATA, 2, *)
        If $data(@ref) < 10 {
            Continue
        }
        Do ..Progress(0.5, "Checking DICOM data in "_db)
        Kill refs
        Set why = "", ns = ""
        For {
            Set ns = $order(dbs(key, ns))
            Quit:(ns="")||(why'="")
            Set why = ..DicomKeys(ns, .refs)
            Set:why'="" why = ns_": "_why
        }
        If why '= "" {
            Do ..Note("DICOM data in "_db_" not judged: the references of "_why)
            Continue
        }
        Set limit = ##class(isc.bytehunter.data.CounterHistory).ProvenBefore(db, ..#DICOMDATA, ..CutoffLocal())
        Set (count, unproven, bytes) = 0, k = ""
        For {
            Set value = ""
            Set k = $order(@ref@(k), 1, value)
            Quit:k=""
            If $data(refs(k)) {
                Continue
            }
            If (limit '= "") && (k ? 1.N) && (k <= limit) {
                Set size = ..ObjectBytes(ref, k, value)
                Set ^||bh.o("cand", "dicomdata", k) = size, count = count + 1, bytes = bytes + size
            } Else {
                Set unproven = unproven + 1
            }
        }
        Set proof = $select(limit="": "None: the counter history of "_..#DICOMDATA_" does not reach back to "_..CutoffLocal()_" yet",
            1: "Keys at or below "_limit_" were handed out before "_..CutoffLocal()_": value of the "_..#DICOMDATA_" counter then, from the counter history")
        Do ..AddFinding("dicom-data-without-document", judged, db, ..#DICOMDATA, count, unproven, bytes, 1, "high", proof,
            "Data of DICOM data objects (a document's CommandSet and MutableDataSet) that no DICOM document, nor any other stored object,"
            _ " refers to: documents built in memory and never saved leave it behind. Size: the stored length of their nodes.", "dicomdata")
    }
}

/// refs(key) = "" for the DICOM data keys the stored objects of <var>namespace</var> refer to: every persistent class with a
/// stored property whose type is a DICOM data object (EnsLib.DICOM.Util.Data, embedded, so a column "<property>_..Key"),
/// DICOM documents among them. Returns why they could not all be read, "" when they could. Runs in the analysed namespace.
ClassMethod DicomKeys(namespace As %String, ByRef refs) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Try {
        Quit:'##class(%Dictionary.CompiledClass).%ExistsId("EnsLib.DICOM.Util.Data")
        Set rs = ..Exec("SELECT p.parent AS Class, p.Name AS Property, p.Type FROM %Dictionary.CompiledProperty p"
            _ " JOIN %Dictionary.CompiledClass c ON c.ID = p.parent JOIN %Dictionary.CompiledClass t ON t.ID = p.Type"
            _ " WHERE c.ClassType = 'persistent' AND t.ClassType = 'serial' AND p.Storable = 1 AND p.Collection IS NULL")
        While ..Fetch(rs) {
            Continue:'$classmethod(rs.Type, "%Extends", "EnsLib.DICOM.Util.Data")
            Set class = ##class(%Dictionary.CompiledClass).%OpenId(rs.Class)
            Continue:'$isobject(class)||(class.SqlTableName="")
            Set table = class.SqlSchemaName _ "." _ class.SqlTableName, prop = rs.Property
            // the embedded Key's column: "<property>__Key" (Key is a reserved word)
            Set columns = ..Exec("SELECT COLUMN_NAME FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = ? AND TABLE_NAME = ? AND COLUMN_NAME %STARTSWITH ?",
                class.SqlSchemaName, class.SqlTableName, prop_"_")
            While ..Fetch(columns) {
                Set column = columns.%GetData(1)
                Continue:$zconvert($piece(column, "_", $length(column, "_")), "U")'="KEY"
                Continue:$data(done(table, column))
                Set done(table, column) = ""
                Set keys = ..Exec("SELECT """_column_""" FROM "_table_" WHERE """_column_""" IS NOT NULL")
                While ..Fetch(keys) {
                    Set refs(keys.%GetData(1)) = ""
                }
            }
        }
    } Catch ex {
        Return $system.Status.GetOneErrorText(ex.AsStatus())
    }
    Quit ""
}

/// Deleting (see orphans.Cleaner): once per deletion the references of every interop namespace that keeps ^EnsDICOM.Data
/// in this database are read again; then the key must still exist, still have the size the scan measured, and no
/// stored object may refer to it
ClassMethod Verify(finding As isc.bytehunter.data.OrphanFinding, key As %String, bytes As %String, ByRef context, Output reason As %String) As %Boolean
{
    Set reason = ""
    If '$data(context("dicomready")) {
        Set context("dicomready") = ..DicomDataReady(finding, .context)
    }
    If context("dicomready") '= "" {
        Set reason = context("dicomready")
        Quit 0
    }
    Set ref = context("dataref")
    If '$data(@ref@(key)) {
        Set reason = "it is gone already"
        Quit 0
    }
    Set size = ..ObjectBytes(ref, key, $get(@ref@(key)))
    If size '= bytes {
        Set reason = "its size changed since the scan ("_bytes_" to "_size_" bytes): it is in use"
        Quit 0
    }
    If $data(context("refs", key)) {
        Set reason = "an object refers to it now"
        Quit 0
    }
    Set context("owned", key) = $listbuild($listbuild(..#DICOMDATA, key, ""))
    Quit 1
}

/// The DICOM data of the finding's database, and the keys every interop namespace that keeps it there refers to now:
/// context("dataref") and context("refs", key). Returns why not, "" when read.
ClassMethod DicomDataReady(finding As isc.bytehunter.data.OrphanFinding, ByRef context) As %String [ Private ]
{
    Set dbKey = ..Key(finding.Namespace, ..#DICOMDATA)
    Quit:dbKey="" ..#DICOMDATA_" is not in a local database in "_finding.Namespace
    Set moved = ..Moved(finding, $piece(dbKey, "|"))
    Quit:moved'="" moved
    Set context("dataref") = "^|""^^" _ $piece(dbKey, "|") _ """|" _ $extract(..#DICOMDATA, 2, *)
    $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.all))
    Set ns = ""
    For {
        Set ns = $order(all(ns))
        Quit:ns=""
        If '##class(%EnsembleMgr).IsEnsembleNamespace(ns) || (..Key(ns, ..#DICOMDATA) '= dbKey) {
            Continue
        }
        Kill refs
        Set why = ..DicomKeys(ns, .refs)
        Return:why'="" "the references in "_ns_" could not be read: "_why
        Merge context("refs") = refs
    }
    Quit ""
}

/// Export the keys' nodes to one file, see Analyzer:ExportNodes
ClassMethod ExportBatch(finding As isc.bytehunter.data.OrphanFinding, ByRef keys, file As %String, ByRef context) As %Status
{
    Set key = ""
    For {
        Set key = $order(keys(key))
        Quit:key=""
        Set nodes(key, 1) = $listbuild($name(@context("dataref")@(key)), "", key)
    }
    Quit ..ExportNodes(.nodes, file)
}

/// Kill the key's node
ClassMethod Delete(finding As isc.bytehunter.data.OrphanFinding, key As %String, ByRef context) As %Status
{
    Kill context("owned", key)
    Kill @context("dataref")@(key)
    Quit $$$OK
}

ClassMethod RestoreBatch(deletion As isc.bytehunter.data.Deletion, ByRef keys, file As %String) As %Status
{
    Quit ..RestoreNodes(file, .keys)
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
