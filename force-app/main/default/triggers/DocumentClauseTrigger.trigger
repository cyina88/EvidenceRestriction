trigger DocumentClauseTrigger on DocumentClause (after update) {
    DocumentClauseTriggerHandler.syncPlainText(Trigger.new, Trigger.oldMap);
}
