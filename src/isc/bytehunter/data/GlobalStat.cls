/// Size of one global in one database in a snapshot
Class isc.bytehunter.data.GlobalStat Extends %Persistent
{

Property Snapshot As isc.bytehunter.data.Snapshot [ Required ];

/// Database name
Property Database As %String(MAXLEN = 200) [ Required ];

/// Global name without the leading ^. Exact collation: ^W and ^w are different globals.
Property Name As %String(COLLATION = "EXACT", MAXLEN = 500) [ Required ];

Property AllocatedMB As %Numeric(SCALE = 3);

/// Only filled in exact mode
Property UsedMB As %Numeric(SCALE = 3);

Index SnapshotIdx On Snapshot;

Index SnapshotDbNameIdx On (Snapshot, Database, Name) [ Unique ];

}
