// Run the MATCH batch job to find Prospect→Client duplicates.
// Results are stored on Contact.MasterContact__c and Contact.MergeApproved__c.
// Review matched records before running runMerge.apex.
Id jobId = ContactMergeBatch.runMatch();
System.debug('Match batch job started: ' + jobId);
