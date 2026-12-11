/// What an orphan scan found in one place: for example the bodies without a header in one extent.
/// The full candidate list is in ^isc.bytehunter.Orphans(scan, finding, key).
Class isc.bytehunter.data.OrphanFinding Extends %Persistent
{

Property Scan As isc.bytehunter.data.OrphanScan [ Required ];

/// Analyzer that reported it, such as interop
Property Analyzer As %String(MAXLEN = 100) [ Required ];

/// What was found, such as body-without-header
Property Kind As %String(MAXLEN = 100) [ Required ];

Property Namespace As %String(MAXLEN = 200);

Property Database As %String(MAXLEN = 200);

/// Class, global or folder the candidates are in
Property Target As %String(MAXLEN = 500);

/// Candidates proven old enough: these are the orphans
Property Orphans As %Integer [ InitialExpression = 0 ];

/// Candidates whose age could not be proven: not counted as orphans
Property Unproven As %Integer [ InitialExpression = 0 ];

/// Space of the orphans, see SizeExact
Property Bytes As %Integer;

/// 0: an estimate, count x bytes per object from the class statistics
Property SizeExact As %Boolean [ InitialExpression = 0 ];

Property Confidence As %String(VALUELIST = ",high,medium,low");

/// How the minimum age was proven
Property AgeProof As %String(MAXLEN = 1000);

/// Why the confidence is what it is, and what the analyzer does not cover
Property Notes As %String(MAXLEN = "");

Index ScanIdx On Scan;

}
