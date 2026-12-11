/// A global as seen from a namespace, with the class that owns it and its category.
/// Sizes are copied from GlobalStat so reports need no joins.
Class isc.bytehunter.data.NamespaceGlobal Extends %Persistent
{

Property Snapshot As isc.bytehunter.data.Snapshot [ Required ];

Property Namespace As %String(MAXLEN = 200) [ Required ];

Property Database As %String(MAXLEN = 200) [ Required ];

/// Global name without the leading ^
Property GlobalName As %String(COLLATION = "EXACT", MAXLEN = 500) [ Required ];

Property AllocatedMB As %Numeric(SCALE = 3);

Property UsedMB As %Numeric(SCALE = 3);

/// Extent root class that stores data in this global, "" when unknown
Property ClassName As %String(MAXLEN = 500);

/// Number of classes that store data in this global
Property ClassCount As %Integer;

/// See isc.bytehunter.Categorizer
Property Category As %String(MAXLEN = 100);

Property IsSystem As %Boolean;

/// Global is split over databases by subscript level mapping
Property SubscriptMapped As %Boolean;

Index SnapshotIdx On Snapshot;

Index SnapshotNsIdx On (Snapshot, Namespace);

Index CategoryIdx On Category [ Type = bitmap ];

}
