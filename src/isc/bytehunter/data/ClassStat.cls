/// Space and object count of one class in one namespace in a snapshot.
/// Sizes add up the globals of the class that the namespace sees.
Class isc.bytehunter.data.ClassStat Extends %Persistent
{

Property Snapshot As isc.bytehunter.data.Snapshot [ Required ];

Property Namespace As %String(MAXLEN = 200) [ Required ];

/// Extent root class
Property ClassName As %String(MAXLEN = 500) [ Required ];

Property Category As %String(MAXLEN = 100);

/// All globals of the class are in system databases
Property IsSystem As %Boolean;

Property GlobalCount As %Integer;

Property AllocatedMB As %Numeric(SCALE = 3);

/// Only filled in exact mode
Property UsedMB As %Numeric(SCALE = 3);

/// Number of objects, see CountMethod
Property ObjectCount As %Integer;

/// exact: counted from the bitmap extent index. ids: last ID handed out, deleted
/// objects are not subtracted. Empty when the class has neither.
Property CountMethod As %String(VALUELIST = ",exact,ids");

Index SnapshotIdx On Snapshot;

Index SnapshotNsIdx On (Snapshot, Namespace);

Index NsClassIdx On (Namespace, ClassName);

}
