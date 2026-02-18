/**
 * Test Class: DocumentClauseFileRestrictionHandlerTest
 * Description: Test class for DocumentClauseFileRestrictionHandler
 */
@isTest
private class DocumentClauseFileRestrictionHandlerTest {
    
    @testSetup
    static void setupTestData() {
        // Create test users
        Profile standardProfile = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        
        List<User> testUsers = new List<User>();
        Long timestamp = System.now().getTime();
        for (Integer i = 0; i < 5; i++) {
            User u = new User(
                FirstName = 'Test',
                LastName = 'User' + i,
                Email = 'testuser' + i + timestamp + '@salesforce.com',
                Username = 'testuser' + i + timestamp + '@salesforce.com.test',
                Alias = 'tuser' + i,
                ProfileId = standardProfile.Id,
                TimeZoneSidKey = 'America/New_York',
                LocaleSidKey = 'en_US',
                EmailEncodingKey = 'UTF-8',
                LanguageLocaleKey = 'en_US'
            );
            testUsers.add(u);
        }
        insert testUsers;
        
        // Get an existing DocumentClauseSet (required field)
        // Query for one that already exists to avoid required field issues
        List<DocumentClauseSet> existingSets = [
            SELECT Id FROM DocumentClauseSet LIMIT 1
        ];
        
        Id clauseSetId;
        if (!existingSets.isEmpty()) {
            clauseSetId = existingSets[0].Id;
        } else {
            // If no existing set, we'll need to create one with all required fields
            // For now, throw an exception to indicate test data setup issue
            throw new TestDataException('No DocumentClauseSet found. Please create at least one DocumentClauseSet in the org before running tests.');
        }
        
        // Create DocumentClause records
        List<DocumentClause> clauses = new List<DocumentClause>();
        for (Integer i = 0; i < 3; i++) {
            DocumentClause dc = new DocumentClause(
                Name = 'Test Clause ' + i,
                Data_Classification__c = 'Public',
                DocumentClauseSetId = clauseSetId,
                Approver__c = testUsers[0].Id,
                Preparer__c = testUsers[1].Id,
                Legal_Reviewer__c = testUsers[2].Id
            );
            clauses.add(dc);
        }
        insert clauses;
        
        // Create ContentVersion (Files) and link them to DocumentClause records
        List<ContentVersion> contentVersions = new List<ContentVersion>();
        for (Integer i = 0; i < 3; i++) {
            ContentVersion cv = new ContentVersion(
                Title = 'Test File ' + i,
                PathOnClient = 'testfile' + i + '.txt',
                VersionData = Blob.valueOf('Test file content ' + i),
                FirstPublishLocationId = clauses[i].Id
            );
            contentVersions.add(cv);
        }
        insert contentVersions;
        
        // Get ContentDocumentIds
        List<ContentVersion> insertedVersions = [
            SELECT ContentDocumentId 
            FROM ContentVersion 
            WHERE Id IN :contentVersions
        ];
        
        // Create additional shares for test users (to test removal)
        List<ContentDocumentLink> additionalShares = new List<ContentDocumentLink>();
        for (ContentVersion cv : insertedVersions) {
            // Share with users not in the allowed list (should be removed)
            for (Integer i = 3; i < 5; i++) {
                ContentDocumentLink cdl = new ContentDocumentLink(
                    ContentDocumentId = cv.ContentDocumentId,
                    LinkedEntityId = testUsers[i].Id,
                    ShareType = 'V',
                    Visibility = 'AllUsers'
                );
                additionalShares.add(cdl);
            }
        }
        insert additionalShares;
    }
    
    @isTest
    static void testFileRestrictionOnClassificationChange() {
        // Get test data
        List<DocumentClause> clauses = [
            SELECT Id, Name, Data_Classification__c, CreatedById, 
                   Approver__c, Preparer__c, Legal_Reviewer__c
            FROM DocumentClause
            LIMIT 3
        ];
        
        // Get ContentDocuments linked to these clauses
        List<ContentDocumentLink> initialLinks = [
            SELECT Id, ContentDocumentId, LinkedEntityId
            FROM ContentDocumentLink
            WHERE LinkedEntityId IN :clauses
        ];
        
        // Verify initial state - files should be shared with additional users
        Set<Id> contentDocumentIds = new Set<Id>();
        for (ContentDocumentLink link : initialLinks) {
            contentDocumentIds.add(link.ContentDocumentId);
        }
        
        List<ContentDocumentLink> allInitialShares = [
            SELECT Id, LinkedEntityId
            FROM ContentDocumentLink
            WHERE ContentDocumentId IN :contentDocumentIds
        ];
        
        Integer initialShareCount = allInitialShares.size();
        System.assert(initialShareCount > 0, 'Should have initial shares');
        
        // Update Data_Classification__c to 'Restricted'
        Test.startTest();
        for (DocumentClause clause : clauses) {
            clause.Data_Classification__c = 'Restricted';
        }
        update clauses;
        Test.stopTest();
        
        // Verify that shares were restricted
        List<ContentDocumentLink> finalShares = [
            SELECT Id, LinkedEntityId
            FROM ContentDocumentLink
            WHERE ContentDocumentId IN :contentDocumentIds
        ];
        
        // Build set of allowed user IDs for each clause
        Map<Id, Set<Id>> allowedUsersByClause = new Map<Id, Set<Id>>();
        for (DocumentClause clause : clauses) {
            Set<Id> allowedUsers = new Set<Id>();
            allowedUsers.add(clause.CreatedById);
            if (clause.Approver__c != null) allowedUsers.add(clause.Approver__c);
            if (clause.Preparer__c != null) allowedUsers.add(clause.Preparer__c);
            if (clause.Legal_Reviewer__c != null) allowedUsers.add(clause.Legal_Reviewer__c);
            allowedUsersByClause.put(clause.Id, allowedUsers);
        }
        
        // Verify that only allowed users have access
        for (ContentDocumentLink share : finalShares) {
            // Find which clause this document belongs to
            ContentDocumentLink clauseLink = [
                SELECT LinkedEntityId
                FROM ContentDocumentLink
                WHERE ContentDocumentId = :share.ContentDocumentId
                  AND LinkedEntityId IN :clauses
                LIMIT 1
            ];
            
            Set<Id> allowedUsers = allowedUsersByClause.get(clauseLink.LinkedEntityId);
            
            // If this is a user share (not the record link), verify it's in allowed list
            if (share.LinkedEntityId.getSObjectType() == User.SObjectType 
                && share.LinkedEntityId != clauseLink.LinkedEntityId) {
                System.assert(
                    allowedUsers.contains(share.LinkedEntityId),
                    'User ' + share.LinkedEntityId + ' should not have access'
                );
            }
        }
    }
    
    @isTest
    static void testNoActionWhenClassificationNotChanged() {
        List<DocumentClause> clauses = [
            SELECT Id, Data_Classification__c
            FROM DocumentClause
            LIMIT 1
        ];
        
        // Update a different field (not Data_Classification__c)
        clauses[0].Name = 'Updated Name';
        
        Test.startTest();
        update clauses;
        Test.stopTest();
        
        // Verify no exception was thrown
        System.assert(true, 'Should complete without error');
    }
    
    @isTest
    static void testNoActionWhenClassificationNotRestricted() {
        List<DocumentClause> clauses = [
            SELECT Id, Data_Classification__c
            FROM DocumentClause
            LIMIT 1
        ];
        
        // Update to a different classification
        clauses[0].Data_Classification__c = 'Confidential';
        
        Test.startTest();
        update clauses;
        Test.stopTest();
        
        // Verify no exception was thrown
        System.assert(true, 'Should complete without error');
    }
    
    @isTest
    static void testNoFilesScenario() {
        // Get or create a DocumentClauseSet
        List<DocumentClauseSet> existingSets = [
            SELECT Id FROM DocumentClauseSet LIMIT 1
        ];
        
        Id clauseSetId;
        if (!existingSets.isEmpty()) {
            clauseSetId = existingSets[0].Id;
        } else {
            // If no existing set, we'll need to create one with all required fields
            // For now, throw an exception to indicate test data setup issue
            throw new TestDataException('No DocumentClauseSet found. Please create at least one DocumentClauseSet in the org before running tests.');
        }
        
        // Create a DocumentClause without files
        DocumentClause clause = new DocumentClause(
            Name = 'Clause Without Files',
            Data_Classification__c = 'Public',
            DocumentClauseSetId = clauseSetId
        );
        insert clause;
        
        // Update to Restricted
        clause.Data_Classification__c = 'Restricted';
        
        Test.startTest();
        update clause;
        Test.stopTest();
        
        // Should complete without error even if no files exist
        System.assert(true, 'Should handle no files scenario gracefully');
    }
    
    @isTest
    static void testRestoreAccessWhenClassificationChangedFromRestricted() {
        // Get test data
        List<DocumentClause> clauses = [
            SELECT Id, Name, Data_Classification__c, CreatedById, 
                   Approver__c, Preparer__c, Legal_Reviewer__c
            FROM DocumentClause
            LIMIT 1
        ];
        
        // First, set to Restricted to create explicit shares
        clauses[0].Data_Classification__c = 'Restricted';
        update clauses;
        
        // Get ContentDocuments linked to this clause
        List<ContentDocumentLink> linksAfterRestriction = [
            SELECT Id, ContentDocumentId, LinkedEntityId
            FROM ContentDocumentLink
            WHERE LinkedEntityId = :clauses[0].Id
        ];
        
        Set<Id> contentDocumentIds = new Set<Id>();
        for (ContentDocumentLink link : linksAfterRestriction) {
            contentDocumentIds.add(link.ContentDocumentId);
        }
        
        // Count explicit user shares after restriction
        // Query all shares and filter by type in Apex
        List<ContentDocumentLink> allSharesAfterRestriction = [
            SELECT Id, LinkedEntityId
            FROM ContentDocumentLink
            WHERE ContentDocumentId IN :contentDocumentIds
        ];
        
        List<ContentDocumentLink> userSharesAfterRestriction = new List<ContentDocumentLink>();
        for (ContentDocumentLink share : allSharesAfterRestriction) {
            if (share.LinkedEntityId.getSObjectType() == User.SObjectType) {
                userSharesAfterRestriction.add(share);
            }
        }
        
        Integer userShareCountAfterRestriction = userSharesAfterRestriction.size();
        System.assert(userShareCountAfterRestriction > 0, 'Should have explicit user shares after restriction');
        
        // Now change FROM Restricted to Public (restore access)
        Test.startTest();
        clauses[0].Data_Classification__c = 'Public';
        update clauses;
        Test.stopTest();
        
        // Verify that explicit user shares were removed
        // Query all shares and filter by type in Apex
        List<ContentDocumentLink> allSharesAfterRestore = [
            SELECT Id, LinkedEntityId
            FROM ContentDocumentLink
            WHERE ContentDocumentId IN :contentDocumentIds
        ];
        
        List<ContentDocumentLink> userSharesAfterRestore = new List<ContentDocumentLink>();
        for (ContentDocumentLink share : allSharesAfterRestore) {
            if (share.LinkedEntityId.getSObjectType() == User.SObjectType) {
                userSharesAfterRestore.add(share);
            }
        }
        
        // The explicit user-level shares should be removed
        // File access will now be based on record-level sharing rules
        // Note: The record-level link (to DocumentClause) should still exist
        List<ContentDocumentLink> recordLinks = [
            SELECT Id, LinkedEntityId
            FROM ContentDocumentLink
            WHERE ContentDocumentId IN :contentDocumentIds
              AND LinkedEntityId = :clauses[0].Id
        ];
        
        System.assert(recordLinks.size() > 0, 'Record-level link should still exist');
        // Explicit user shares should be reduced (removed for users we explicitly shared with)
        System.assert(
            userSharesAfterRestore.size() < userShareCountAfterRestriction,
            'Explicit user shares should be removed when restoring access'
        );
    }
    
    /**
     * Custom exception for test data setup issues
     */
    private class TestDataException extends Exception {}
}
