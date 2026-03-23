// Run the MERGE batch job to physically merge all Prospects where MergeApproved__c = true.
// Only run after reviewing matches produced by runMatch.apex.
// Uncheck MergeApproved__c on any Contact records you do NOT want merged before running this.
Id jobId = ContactMergeBatch.runMerge();
System.debug('Merge batch job started: ' + jobId);
