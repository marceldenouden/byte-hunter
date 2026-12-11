/// Physical statistics of one database file in a snapshot
Class isc.bytehunter.data.DatabaseStat Extends %Persistent
{

Property Snapshot As isc.bytehunter.data.Snapshot [ Required ];

Property Name As %String(MAXLEN = 200) [ Required ];

Property Directory As %String(MAXLEN = 1000);

/// Size of the IRIS.DAT file
Property SizeMB As %Numeric(SCALE = 3);

/// Maximum size, 0 = unlimited
Property MaxSizeMB As %Numeric(SCALE = 3);

/// Free space inside the file
Property FreeMB As %Numeric(SCALE = 3);

Property ExpansionMB As %Numeric(SCALE = 3);

Property BlockSize As %Integer;

/// Space allocated to globals (sum of GlobalStat.AllocatedMB)
Property AllocatedMB As %Numeric(SCALE = 3);

/// Space actually used by global data, only filled in exact mode
Property UsedMB As %Numeric(SCALE = 3);

Property GlobalCount As %Integer;

Property Mounted As %Boolean;

Property ReadOnly As %Boolean;

/// One of the databases installed with IRIS (IRISSYS, IRISLIB, ENSLIB, HSLIB, ...)
Property IsSystem As %Boolean;

/// Database lives on another server (ECP), not scanned
Property IsRemote As %Boolean;

/// Why the globals of this database could not be scanned
Property Error As %String(MAXLEN = "");

/// The folder the database's file streams go to: outside the database file
Property StreamFolder As %String(MAXLEN = 1000);

/// Size of the files in the stream folder, "" when it does not exist
Property StreamMB As %Numeric(SCALE = 3);

Property StreamFiles As %Integer;

Index SnapshotIdx On Snapshot;

Index SnapshotNameIdx On (Snapshot, Name) [ Unique ];

}
