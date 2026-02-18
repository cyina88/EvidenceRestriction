/**
 * Handler Class: DocumentClauseFileRestrictionHandler
 * Description: Manages file access restrictions based on DocumentClause.Data_Classification__c
 * 
 * When Data_Classification__c is updated to 'Restricted':
 * 1. Finds all ContentDocumentLink records related to the DocumentClause
 * 2. Removes existing user shares not in the allowed list
 * 3. Creates new shares only for:
 *    - CreatedById (user who created the DocumentClause)
 *    - Approver__c
 *    - Preparer__c
 *    - Legal_Reviewer__c
 * 
 * When Data_Classification__c is updated FROM 'Restricted' to anything else:
 * 1. Removes explicit user-level shares created during restriction
 * 2. Restores normal access based on record-level sharing rules
 */
public class DocumentClauseFileRestrictionHandler {
    
    private static final String RESTRICTED_CLASSIFICATION = 'Restricted';
    
    /**
     * Main handler method called from trigger
     * @param newRecords List of updated DocumentClause records
     * @param oldMap Map of old DocumentClause records (Id -> DocumentClause)
     */
    public static void handleFileRestriction(List<DocumentClause> newRecords, Map<Id, DocumentClause> oldMap) {
        // Identify records where Data_Classification__c changed
        List<DocumentClause> recordsToRestrict = new List<DocumentClause>();
        List<DocumentClause> recordsToRestore = new List<DocumentClause>();
        
        for (DocumentClause newRecord : newRecords) {
            DocumentClause oldRecord = oldMap.get(newRecord.Id);
            
            if (oldRecord == null) {
                continue; // Skip if no old record (shouldn't happen in after update)
            }
            
            // Check if Data_Classification__c changed to 'Restricted'
            if (oldRecord.Data_Classification__c != RESTRICTED_CLASSIFICATION
                && newRecord.Data_Classification__c == RESTRICTED_CLASSIFICATION) {
                recordsToRestrict.add(newRecord);
            }
            // Check if Data_Classification__c changed FROM 'Restricted' to something else
            else if (oldRecord.Data_Classification__c == RESTRICTED_CLASSIFICATION
                     && newRecord.Data_Classification__c != RESTRICTED_CLASSIFICATION) {
                recordsToRestore.add(newRecord);
            }
        }
        
        if (!recordsToRestrict.isEmpty()) {
            restrictFileAccess(recordsToRestrict);
        }
        
        if (!recordsToRestore.isEmpty()) {
            restoreFileAccess(recordsToRestore);
        }
    }
    
    /**
     * Restricts file access for the specified DocumentClause records
     * @param documentClauses List of DocumentClause records to process
     */
    private static void restrictFileAccess(List<DocumentClause> documentClauses) {
        Set<Id> documentClauseIds = new Set<Id>();
        Map<Id, Set<Id>> documentClauseToUserIds = new Map<Id, Set<Id>>();
        
        // Collect DocumentClause IDs and build map of allowed users
        for (DocumentClause dc : documentClauses) {
            documentClauseIds.add(dc.Id);
            Set<Id> allowedUserIds = new Set<Id>();
            
            // Add CreatedById (user who created the record)
            if (dc.CreatedById != null) {
                allowedUserIds.add(dc.CreatedById);
            }
            
            // Add Approver__c
            if (dc.Approver__c != null) {
                allowedUserIds.add(dc.Approver__c);
            }
            
            // Add Preparer__c
            if (dc.Preparer__c != null) {
                allowedUserIds.add(dc.Preparer__c);
            }
            
            // Add Legal_Reviewer__c
            if (dc.Legal_Reviewer__c != null) {
                allowedUserIds.add(dc.Legal_Reviewer__c);
            }
            
            documentClauseToUserIds.put(dc.Id, allowedUserIds);
        }
        
        // Query ContentDocumentLink records related to these DocumentClause records
        // ContentDocumentLink links ContentDocuments (Files) to records via LinkedEntityId
        List<ContentDocumentLink> existingLinks = [
            SELECT Id, ContentDocumentId, LinkedEntityId, ShareType, Visibility
            FROM ContentDocumentLink
            WHERE LinkedEntityId IN :documentClauseIds
        ];
        
        if (existingLinks.isEmpty()) {
            return; // No files to restrict
        }
        
        // Group links by DocumentClause (LinkedEntityId)
        Map<Id, List<ContentDocumentLink>> linksByDocumentClause = new Map<Id, List<ContentDocumentLink>>();
        Set<Id> contentDocumentIds = new Set<Id>();
        
        for (ContentDocumentLink link : existingLinks) {
            if (!linksByDocumentClause.containsKey(link.LinkedEntityId)) {
                linksByDocumentClause.put(link.LinkedEntityId, new List<ContentDocumentLink>());
            }
            linksByDocumentClause.get(link.LinkedEntityId).add(link);
            contentDocumentIds.add(link.ContentDocumentId);
        }
        
        // Get all existing shares for these ContentDocuments
        List<ContentDocumentLink> allDocumentShares = [
            SELECT Id, ContentDocumentId, LinkedEntityId, ShareType, Visibility
            FROM ContentDocumentLink
            WHERE ContentDocumentId IN :contentDocumentIds
        ];
        
        // Build map of ContentDocumentId -> List of shares
        Map<Id, List<ContentDocumentLink>> sharesByContentDocument = new Map<Id, List<ContentDocumentLink>>();
        for (ContentDocumentLink share : allDocumentShares) {
            if (!sharesByContentDocument.containsKey(share.ContentDocumentId)) {
                sharesByContentDocument.put(share.ContentDocumentId, new List<ContentDocumentLink>());
            }
            sharesByContentDocument.get(share.ContentDocumentId).add(share);
        }
        
        // Process each DocumentClause
        List<ContentDocumentLink> linksToDelete = new List<ContentDocumentLink>();
        List<ContentDocumentLink> linksToInsert = new List<ContentDocumentLink>();
        Set<String> existingShareKeys = new Set<String>(); // Track existing shares to avoid duplicates
        
        for (Id documentClauseId : documentClauseIds) {
            Set<Id> allowedUserIds = documentClauseToUserIds.get(documentClauseId);
            List<ContentDocumentLink> clauseLinks = linksByDocumentClause.get(documentClauseId);
            
            if (clauseLinks == null || clauseLinks.isEmpty()) {
                continue;
            }
            
            // Get all ContentDocuments for this DocumentClause
            Set<Id> clauseContentDocumentIds = new Set<Id>();
            for (ContentDocumentLink clauseLink : clauseLinks) {
                clauseContentDocumentIds.add(clauseLink.ContentDocumentId);
            }
            
            // Process each ContentDocument linked to this DocumentClause
            for (Id contentDocumentId : clauseContentDocumentIds) {
                List<ContentDocumentLink> documentShares = sharesByContentDocument.get(contentDocumentId);
                
                if (documentShares == null) {
                    continue;
                }
                
                // Remove all existing user shares that are not in the allowed list
                // Also remove shares to other records (groups, etc.) if needed
                for (ContentDocumentLink share : documentShares) {
                    // Keep the link to the DocumentClause record itself
                    if (share.LinkedEntityId == documentClauseId) {
                        continue;
                    }
                    
                    // Check if this is a user share
                    String sObjectType = String.valueOf(share.LinkedEntityId.getSObjectType());
                    
                    // If it's a user share and not in allowed list, mark for deletion
                    if (sObjectType == 'User' && !allowedUserIds.contains(share.LinkedEntityId)) {
                        linksToDelete.add(share);
                    }
                }
                
                // Create new shares for allowed users if they don't already exist
                for (Id userId : allowedUserIds) {
                    String shareKey = contentDocumentId + '_' + userId;
                    if (existingShareKeys.contains(shareKey)) {
                        continue; // Already queued for insertion
                    }
                    
                    Boolean shareExists = false;
                    for (ContentDocumentLink existingShare : documentShares) {
                        if (existingShare.LinkedEntityId == userId) {
                            shareExists = true;
                            break;
                        }
                    }
                    
                    if (!shareExists) {
                        ContentDocumentLink newShare = new ContentDocumentLink();
                        newShare.ContentDocumentId = contentDocumentId;
                        newShare.LinkedEntityId = userId;
                        newShare.ShareType = 'V'; // Viewer access
                        newShare.Visibility = 'AllUsers'; // File visibility setting
                        linksToInsert.add(newShare);
                        existingShareKeys.add(shareKey);
                    }
                }
            }
        }
        
        // Perform DML operations
        try {
            if (!linksToDelete.isEmpty()) {
                delete linksToDelete;
            }
            
            if (!linksToInsert.isEmpty()) {
                insert linksToInsert;
            }
        } catch (DmlException e) {
            // Log error and throw exception
            System.debug('Error restricting file access: ' + e.getMessage());
            throw new FileRestrictionException('Failed to restrict file access: ' + e.getMessage());
        }
    }
    
    /**
     * Restores normal file access when Data_Classification__c changes from 'Restricted' to another value
     * Removes explicit user-level shares to allow default Salesforce sharing rules to apply
     * @param documentClauses List of DocumentClause records to restore access for
     */
    private static void restoreFileAccess(List<DocumentClause> documentClauses) {
        Set<Id> documentClauseIds = new Set<Id>();
        Map<Id, Set<Id>> documentClauseToUserIds = new Map<Id, Set<Id>>();
        
        // Collect DocumentClause IDs and build map of users who had explicit access
        for (DocumentClause dc : documentClauses) {
            documentClauseIds.add(dc.Id);
            Set<Id> restrictedUserIds = new Set<Id>();
            
            // These are the users we explicitly granted access to during restriction
            // We'll remove their explicit shares to restore default sharing behavior
            
            // Add CreatedById (user who created the record)
            if (dc.CreatedById != null) {
                restrictedUserIds.add(dc.CreatedById);
            }
            
            // Add Approver__c
            if (dc.Approver__c != null) {
                restrictedUserIds.add(dc.Approver__c);
            }
            
            // Add Preparer__c
            if (dc.Preparer__c != null) {
                restrictedUserIds.add(dc.Preparer__c);
            }
            
            // Add Legal_Reviewer__c
            if (dc.Legal_Reviewer__c != null) {
                restrictedUserIds.add(dc.Legal_Reviewer__c);
            }
            
            documentClauseToUserIds.put(dc.Id, restrictedUserIds);
        }
        
        // Query ContentDocumentLink records related to these DocumentClause records
        List<ContentDocumentLink> existingLinks = [
            SELECT Id, ContentDocumentId, LinkedEntityId
            FROM ContentDocumentLink
            WHERE LinkedEntityId IN :documentClauseIds
        ];
        
        if (existingLinks.isEmpty()) {
            return; // No files to restore
        }
        
        // Get all ContentDocument IDs
        Set<Id> contentDocumentIds = new Set<Id>();
        for (ContentDocumentLink link : existingLinks) {
            contentDocumentIds.add(link.ContentDocumentId);
        }
        
        // Get all user-level shares for these ContentDocuments
        // We'll remove shares for users who were explicitly granted access during restriction
        List<ContentDocumentLink> allDocumentShares = [
            SELECT Id, ContentDocumentId, LinkedEntityId, ShareType, Visibility
            FROM ContentDocumentLink
            WHERE ContentDocumentId IN :contentDocumentIds
        ];
        
        // Build map of ContentDocumentId -> List of shares
        Map<Id, List<ContentDocumentLink>> sharesByContentDocument = new Map<Id, List<ContentDocumentLink>>();
        for (ContentDocumentLink share : allDocumentShares) {
            if (!sharesByContentDocument.containsKey(share.ContentDocumentId)) {
                sharesByContentDocument.put(share.ContentDocumentId, new List<ContentDocumentLink>());
            }
            sharesByContentDocument.get(share.ContentDocumentId).add(share);
        }
        
        // Find which ContentDocuments belong to which DocumentClause
        Map<Id, Id> contentDocumentToDocumentClause = new Map<Id, Id>();
        for (ContentDocumentLink link : existingLinks) {
            contentDocumentToDocumentClause.put(link.ContentDocumentId, link.LinkedEntityId);
        }
        
        // Collect shares to delete (explicit user-level shares we created)
        List<ContentDocumentLink> linksToDelete = new List<ContentDocumentLink>();
        
        for (Id contentDocumentId : contentDocumentIds) {
            Id documentClauseId = contentDocumentToDocumentClause.get(contentDocumentId);
            if (documentClauseId == null) {
                continue;
            }
            
            Set<Id> restrictedUserIds = documentClauseToUserIds.get(documentClauseId);
            if (restrictedUserIds == null || restrictedUserIds.isEmpty()) {
                continue;
            }
            
            List<ContentDocumentLink> documentShares = sharesByContentDocument.get(contentDocumentId);
            if (documentShares == null) {
                continue;
            }
            
            // Remove explicit user-level shares for users we granted access to during restriction
            // This restores default sharing behavior based on record-level access
            for (ContentDocumentLink share : documentShares) {
                // Keep the link to the DocumentClause record itself
                if (share.LinkedEntityId == documentClauseId) {
                    continue;
                }
                
                // Check if this is a user share for one of the users we explicitly shared with
                String sObjectType = String.valueOf(share.LinkedEntityId.getSObjectType());
                
                if (sObjectType == 'User' && restrictedUserIds.contains(share.LinkedEntityId)) {
                    // Remove this explicit share to restore default sharing
                    // The file will still be accessible based on record-level sharing rules
                    linksToDelete.add(share);
                }
            }
        }
        
        // Perform DML operation
        try {
            if (!linksToDelete.isEmpty()) {
                delete linksToDelete;
            }
        } catch (DmlException e) {
            // Log error and throw exception
            System.debug('Error restoring file access: ' + e.getMessage());
            throw new FileRestrictionException('Failed to restore file access: ' + e.getMessage());
        }
    }
    
    /**
     * Custom exception class for file restriction errors
     */
    public class FileRestrictionException extends Exception {}
}
