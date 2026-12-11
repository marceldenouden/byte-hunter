/// Physical statistics of all databases defined in the instance
Class isc.bytehunter.collect.Databases
{

/// Databases installed with IRIS / IRIS for Health / HealthShare. HSAALIB and HSPILIB: the code
/// libraries of Health Insight (Active Analytics) and Patient Index.
Parameter SYSTEMDATABASES = ",IRISSYS,IRISLIB,IRISTEMP,IRISAUDIT,IRISLOCALDATA,IRISSECURITY,IRISMETRICS,ENSLIB,HSLIB,HSSYS,HSSYSLOCALTEMP,HSAALIB,HSPILIB,";

/// Returns dbs(name, key) = value for every database, keys:
/// Directory, IsRemote, IsSystem, Mounted, ReadOnly, SizeMB, MaxSizeMB, FreeMB, ExpansionMB, BlockSize, Error,
/// and StreamFolder, StreamMB and StreamFiles for the folder its file streams go to (outside the database file)
ClassMethod Collect(Output dbs) As %Status
{
    Kill dbs
    Set sc = $$$OK
    Try {
        New $Namespace
        Set $Namespace = "%SYS"
        Set rs = ##class(%ResultSet).%New("Config.Databases:List")
        $$$ThrowOnError(rs.Execute("*"))
        While rs.Next() {
            Set name = rs.Get("Name")
            Set dir = rs.Get("Directory")
            Set dbs(name, "Directory") = dir
            Set dbs(name, "IsRemote") = (rs.Get("Server") '= "")
            Set dbs(name, "IsSystem") = ..IsSystem(name)
            Set dbs(name, "Mounted") = 0
            Set dbs(name, "Error") = ""
            Continue:(dbs(name, "IsRemote"))
            Do ..CollectFile(dir, .info)
            Merge dbs(name) = info
            Set folder = ##class(%File).NormalizeDirectory($select(rs.Get("StreamLocation")'="": rs.Get("StreamLocation"), 1: ##class(%File).SubDirectoryName(dir, "stream")))
            Set dbs(name, "StreamFolder") = folder
            Do ..StreamFiles(folder, .files, .bytes)
            Set dbs(name, "StreamFiles") = files, dbs(name, "StreamMB") = $select(files="": "", 1: bytes / 1048576)
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

ClassMethod IsSystem(name As %String) As %Boolean
{
    Quit ..#SYSTEMDATABASES[(","_name_",")
}

/// dirs(database) = directory for every local database, and names(directory key) = database
ClassMethod Directories(Output dirs, Output names)
{
    Do ..LocalDirectories(.dirs)
    Kill names
    Set db = ""
    For {
        Set db = $order(dirs(db), 1, dir)
        Quit:db=""
        Set names(##class(isc.bytehunter.collect.Namespaces).DirectoryKey(dir)) = db
    }
}

/// Runs in %SYS, where only this class and % classes are available
ClassMethod LocalDirectories(Output dirs, Output streams) [ Private ]
{
    Kill dirs, streams
    New $Namespace
    Set $Namespace = "%SYS"
    Set rs = ##class(%ResultSet).%New("Config.Databases:List")
    Do rs.Execute("*")
    While rs.Next() {
        Continue:rs.Get("Server")'=""
        Set dirs(rs.Get("Name")) = rs.Get("Directory")
        Set:rs.Get("StreamLocation")'="" streams(rs.Get("Name")) = rs.Get("StreamLocation")
    }
}

/// folders(database) = the folder the file streams of every local database go to: its StreamLocation
/// setting, by default the stream folder in the database's own folder
ClassMethod StreamFolders(Output folders)
{
    Kill folders
    Do ..LocalDirectories(.dirs, .streams)
    Set db = ""
    For {
        Set db = $order(dirs(db), 1, dir)
        Quit:db=""
        Set folders(db) = ##class(%File).NormalizeDirectory($get(streams(db), ##class(%File).SubDirectoryName(dir, "stream")))
    }
}

/// The number and size of the files in a stream folder; "" when the folder does not exist
ClassMethod StreamFiles(folder As %String, Output files As %Integer, Output bytes As %Integer) [ Private ]
{
    Set (files, bytes) = ""
    Quit:'##class(%File).DirectoryExists(folder)
    Set (files, bytes) = 0
    Set rs = ##class(%ResultSet).%New("%File:FileSet")
    Quit:$$$ISERR(rs.Execute(folder, "*", , 0))
    While rs.Next() {
        Continue:rs.Get("Type")'="F"
        Set files = files + 1, bytes = bytes + rs.Get("Size")
    }
}

/// Statistics of one database file, must run in %SYS
ClassMethod CollectFile(dir As %String, Output info) [ Private ]
{
    Kill info
    Try {
        Set db = ##class(SYS.Database).%OpenId(dir, , .sc)
        If '$isobject(db) {
            Set info("Error") = $system.Status.GetErrorText(sc)
            Quit
        }
        Set info("Mounted") = db.Mounted
        Set info("ReadOnly") = db.ReadOnly
        Set info("SizeMB") = db.Size
        Set info("MaxSizeMB") = db.MaxSize
        Set info("ExpansionMB") = db.ExpansionSize
        Set info("BlockSize") = db.BlockSize
        If 'db.Mounted {
            Set info("Error") = "Database is not mounted"
            Quit
        }
        Set sc = ##class(SYS.Database).GetFreeSpace(dir, .freeMB)
        Set:$$$ISOK(sc) info("FreeMB") = freeMB
    } Catch ex {
        Set info("Error") = ex.DisplayString()
    }
}

}
