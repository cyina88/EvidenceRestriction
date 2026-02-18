# DocumentClause File Access Restriction

## Overview
This solution automatically restricts file access when a DocumentClause record's `Data_Classification__c` field is updated to 'Restricted'. Only specific users will retain access to files related to the DocumentClause record.

## How It Works

### Trigger
- **DocumentClauseTrigger**: Fires `after update` on DocumentClause records
- Detects when `Data_Classification__c` changes to 'Restricted'
- Calls the handler class to process file access restrictions

### Handler Class
- **DocumentClauseFileRestrictionHandler**: Contains the business logic for file restriction

### Process Flow

#### When `Data_Classification__c` is updated TO 'Restricted':
1. Identifies all ContentDocumentLink records (files) linked to the DocumentClause
2. Determines allowed users:
   - User who created the DocumentClause (`CreatedById`)
   - Approver (`Approver__c`)
   - Preparer (`Preparer__c`)
   - Legal Reviewer (`Legal_Reviewer__c`)
   
3. Removes access:
   - Deletes ContentDocumentLink records for users NOT in the allowed list
   - Preserves the ContentDocumentLink to the DocumentClause record itself
   
4. Grants access:
   - Creates ContentDocumentLink records for allowed users if they don't already exist
   - Sets ShareType to 'V' (Viewer) and Visibility to 'AllUsers'

#### When `Data_Classification__c` is updated FROM 'Restricted' to anything else:
1. Identifies all ContentDocumentLink records (files) linked to the DocumentClause
2. Removes explicit user-level shares that were created during restriction:
   - Removes shares for CreatedById, Approver__c, Preparer__c, and Legal_Reviewer__c
   - Preserves the ContentDocumentLink to the DocumentClause record itself
3. Restores normal access:
   - File access returns to default Salesforce sharing behavior
   - Access is now based on record-level sharing rules for the DocumentClause record

## Important Notes

### File Sharing Model
- Files in Salesforce are represented as `ContentDocument` records
- `ContentDocumentLink` records control access:
  - Links to records (DocumentClause) = file is attached to that record
  - Links to users = explicit user-level access
  - Links to groups = group-level access

### Access Control
- The solution removes user-level shares for unauthorized users
- The file remains attached to the DocumentClause record (record-level link is preserved)
- Only the specified users will have explicit user-level access

### Limitations
- This solution manages user-level ContentDocumentLink records
- Group-level shares and record-level sharing rules may still affect access
- For complete isolation, consider also managing ContentDocument SharingPrivacy settings

## Deployment

### Deploy to Org
```bash
sf project deploy start --target-org sustainability-dch
```

### Run Tests
```bash
sf apex run test --class-names DocumentClauseFileRestrictionHandlerTest --target-org sustainability-dch --code-coverage --result-format human --wait 10
```

## Testing
The test class `DocumentClauseFileRestrictionHandlerTest` includes:
- Test for file restriction when classification changes to Restricted
- Test for no action when classification doesn't change
- Test for no action when classification changes to non-Restricted value
- Test for handling DocumentClause records without files

## Usage Example

### Restricting Access:
1. Create a DocumentClause record with files attached
2. Set `Data_Classification__c` to any value other than 'Restricted'
3. Files are accessible based on normal Salesforce sharing rules
4. Update `Data_Classification__c` to 'Restricted'
5. Trigger fires automatically and restricts file access to only:
   - The user who created the DocumentClause
   - Users specified in Approver__c, Preparer__c, and Legal_Reviewer__c fields

### Restoring Access:
1. When `Data_Classification__c` is changed FROM 'Restricted' to any other value (e.g., 'Public', 'Confidential')
2. Trigger fires automatically and removes explicit user-level shares
3. File access returns to normal Salesforce sharing behavior based on record-level sharing rules
4. Users with access to the DocumentClause record will have access to its files

## Troubleshooting

### Files Still Accessible
- Check if users have access through groups or sharing rules
- Verify ContentDocumentLink records were created/deleted correctly
- Review debug logs for any DML errors

### Trigger Not Firing
- Ensure trigger is active
- Verify `Data_Classification__c` field value is exactly 'Restricted' (case-sensitive)
- Check that the field value actually changed (not just updated with same value)

### DML Errors
- Verify all user IDs (Approver__c, Preparer__c, Legal_Reviewer__c) are valid
- Check for duplicate ContentDocumentLink records
- Review governor limits if processing many files
