import '../data/repositories/cashflow_repository.dart';
import '../domain/engines.dart';
import '../domain/models.dart';

class CashflowAnalysis {
  const CashflowAnalysis({
    required this.currentCash,
    required this.forecast,
    required this.deployableCapital,
    required this.requiredReturnSchedule,
  });

  final Money currentCash;
  final CashFlowForecast forecast;
  final Money deployableCapital;
  final List<LiquidityRequirement> requiredReturnSchedule;
}

class CashflowService {
  const CashflowService(this.repository);

  final CashflowRepository repository;

  Money get currentCash => repository.totalCash;

  List<CashFlowEvent> get events => repository.events;

  List<Investment> get investments => repository.investments;

  List<Reminder> get reminders => repository.reminders;

  List<CreditCard> get creditCards => repository.creditCards;

  List<IncomeSource> get incomeSources => repository.incomeSources;

  List<CashFlowEventRevision> revisionsForEvent(String eventId) =>
      repository.revisionsForEvent(eventId);

  bool isEventPosted(String eventId) =>
      repository.cashPostingForEvent(eventId) != null;

  CashFlowEvent? latestSettledCreditCardPayment(String cardId) {
    CashFlowEvent? latest;
    for (final event in repository.events.where(
      (event) =>
          event.id.startsWith('$cardId-') &&
          event.status == CashFlowStatus.settled,
    )) {
      latest = event;
    }
    return latest;
  }

  void createEvent(CashFlowEvent event) => repository.database.transaction(() {
    repository.saveEvent(event, action: 'manual_created');
    _syncCashPosting(event);
    _saveEventReminder(event);
  });

  CashFlowEvent? setCurrentCash({
    required Money balance,
    required DateTime at,
    required String adjustmentId,
  }) {
    if (repository.accountBalance('cash') == null) {
      repository.saveAccount(id: 'cash', name: 'Cash', balance: balance);
      return null;
    }
    return recordBalanceAdjustment(
      adjustmentId: adjustmentId,
      accountId: 'cash',
      actualBalance: balance,
      at: at,
    );
  }

  List<CashFlowEvent> materializeRule(
    CashFlowRule rule, {
    required DateTime through,
  }) => repository.database.transaction(() {
    repository.saveRule(rule);
    final generated = const RecurrenceEngine().expand(rule, through: through);
    for (final event in generated) {
      if (repository.eventById(event.id) == null) {
        repository.saveEvent(event, action: 'rule_generated');
        _saveEventReminder(event);
      }
    }
    return generated;
  });

  List<CashFlowEvent> scheduleIncome(
    IncomeSource income, {
    required DateTime through,
    Money? calculatedNetAmount,
  }) => repository.database.transaction(() {
    repository.saveIncome(income);
    return materializeRule(
      income.toRule(calculatedNetAmount: calculatedNetAmount),
      through: through,
    );
  });

  List<CashFlowEvent> updateIncome(
    IncomeSource income, {
    required DateTime from,
    required DateTime through,
    Money? calculatedNetAmount,
  }) => repository.database.transaction(() {
    final firstDate = dateOnly(from);
    _deleteFutureEstimatedEvents('${income.id}-', firstDate);
    repository.saveIncome(income);
    final rule = income.toRule(calculatedNetAmount: calculatedNetAmount);
    repository.saveRule(rule);
    final generated = const RecurrenceEngine()
        .expand(rule, through: through)
        .where((event) => !event.effectiveDate.isBefore(firstDate))
        .toList(growable: false);
    for (final event in generated) {
      if (repository.eventById(event.id) == null) {
        repository.saveEvent(event, action: 'income_rule_updated');
        _saveEventReminder(event);
      }
    }
    return generated;
  });

  CashFlowEvent scheduleCreditCardStatement(
    CreditCard card,
    DateTime statementDate,
  ) => repository.database.transaction(() {
    repository.saveCreditCard(card);
    final estimate = card.expectedPaymentForStatement(statementDate);
    final existing = repository.eventById(estimate.id);
    final event = existing ?? estimate;
    if (existing == null) {
      repository.saveEvent(estimate, action: 'credit_card_estimated');
    }
    _saveEventReminder(
      event,
      dueDate: statementDate,
      title: '确认 ${card.name} 本期账单金额',
    );
    return event;
  });

  CashFlowEvent addCreditCard(CreditCard card, {required DateTime from}) =>
      scheduleCreditCardStatement(card, card.nextStatementDate(from));

  List<CashFlowEvent> ensureCreditCardForecast({
    required DateTime from,
    required DateTime through,
  }) => repository.database.transaction(() {
    final firstDate = dateOnly(from);
    final lastDate = dateOnly(through);
    if (lastDate.isBefore(firstDate)) {
      throw ArgumentError.value(through, 'through', 'must not precede from');
    }

    final scheduled = <CashFlowEvent>[];
    for (final card in repository.creditCards) {
      var statementDate = card.nextStatementDate(firstDate);
      while (true) {
        final estimate = card.expectedPaymentForStatement(statementDate);
        if (estimate.effectiveDate.isAfter(lastDate)) break;
        final existing = repository.eventById(estimate.id);
        scheduled.add(
          existing ?? scheduleCreditCardStatement(card, statementDate),
        );
        statementDate = clampedDate(
          statementDate.year,
          statementDate.month + 1,
          card.statementDay,
        );
      }
    }
    return List.unmodifiable(scheduled);
  });

  CashFlowEvent updateCreditCard(CreditCard card, {required DateTime from}) =>
      repository.database.transaction(() {
        final firstDate = dateOnly(from);
        final replaceableIds = repository.reminders
            .where(
              (reminder) =>
                  reminder.relatedId.startsWith('${card.id}-') &&
                  !reminder.dueDate.isBefore(firstDate),
            )
            .map((reminder) => reminder.relatedId)
            .toSet();
        for (final event in repository.events.where(
          (event) =>
              replaceableIds.contains(event.id) &&
              event.status == CashFlowStatus.estimated,
        )) {
          _deleteEventReminders(event.id);
          repository.deleteEvent(event.id);
        }
        repository.saveCreditCard(card);
        return scheduleCreditCardStatement(
          card,
          card.nextStatementDate(firstDate),
        );
      });

  CashFlowEvent confirmCreditCardBill(String eventId, Money billAmount) =>
      repository.database.transaction(() {
        final updated = _updateEvent(
          eventId,
          action: 'credit_card_confirmed',
          update: (event) =>
              event.confirm(-_nonNegative(billAmount, 'billAmount')),
        );
        _deleteEventReminders(eventId);
        _saveEventReminder(updated, title: '确认 ${updated.name} 已实际扣款');
        return updated;
      });

  CashFlowEvent settleCreditCardPayment(String eventId, Money deductedAmount) =>
      repository.database.transaction(() {
        final updated = _updateEvent(
          eventId,
          action: 'credit_card_settled',
          update: (event) =>
              event.settle(-_nonNegative(deductedAmount, 'deductedAmount')),
        );
        _syncCashPosting(updated);
        _deleteEventReminders(eventId);
        return updated;
      });

  CashFlowEvent correctSettledCreditCardPayment(
    String eventId,
    Money deductedAmount,
  ) => repository.database.transaction(() {
    final current = _event(eventId);
    if (current.status != CashFlowStatus.settled) {
      throw StateError('Only settled card payments can be corrected');
    }
    final belongsToCard = repository.creditCards.any(
      (card) => current.id.startsWith('${card.id}-'),
    );
    if (!belongsToCard) {
      throw StateError('Event is not linked to a credit card');
    }
    final updated = current.reviseCurrent(
      name: current.name,
      effectiveDate: current.effectiveDate,
      amount: -_nonNegative(deductedAmount, 'deductedAmount'),
    );
    repository.saveEvent(updated, action: 'credit_card_corrected');
    _syncCashPosting(updated);
    return updated;
  });

  CashFlowEvent confirmEvent(String eventId, Money amount) =>
      repository.database.transaction(() {
        final updated = _updateEvent(
          eventId,
          action: 'confirmed',
          update: (event) => event.confirm(amount),
        );
        _saveEventReminder(updated);
        return updated;
      });

  CashFlowEvent settleEvent(String eventId, Money amount) =>
      repository.database.transaction(() {
        final updated = _updateEvent(
          eventId,
          action: 'settled',
          update: (event) => event.settle(amount),
        );
        _syncCashPosting(updated);
        _deleteEventReminders(eventId);
        return updated;
      });

  CashFlowEvent editEvent(
    String eventId, {
    required String name,
    required DateTime effectiveDate,
    required Money amount,
  }) => repository.database.transaction(() {
    final current = _event(eventId);
    final updated = current.reviseCurrent(
      name: name,
      effectiveDate: dateOnly(effectiveDate),
      amount: amount,
    );
    repository.saveEvent(updated, action: 'event_edited');
    _syncCashPosting(updated);
    _saveEventReminder(updated);
    return updated;
  });

  CashFlowEvent postSettledEvent(String eventId) =>
      repository.database.transaction(() {
        final event = _event(eventId);
        if (event.status != CashFlowStatus.settled) {
          throw StateError('Only settled events can be posted to cash');
        }
        _syncCashPosting(event);
        return event;
      });

  CashFlowEvent revertEventStatus(String eventId) =>
      repository.database.transaction(() {
        final current = _event(eventId);
        final reverted = current.revertStatus();
        repository.saveEvent(reverted, action: 'status_reverted');
        _syncCashPosting(reverted);
        _saveEventReminder(reverted);
        return reverted;
      });

  List<CashFlowEvent> createInvestment(Investment investment) =>
      repository.database.transaction(() {
        final existing = repository.investmentById(investment.id);
        final saved = existing ?? investment;
        if (existing == null) {
          repository.saveInvestment(investment);
        }
        final events = saved.initialEvents;
        for (final event in events) {
          if (repository.eventById(event.id) == null) {
            repository.saveEvent(event, action: 'investment_created');
            _syncCashPosting(event);
          }
        }
        if (saved.hasReturnPlan) {
          _saveInvestmentReminder(saved, events.last.id);
        }
        return events
            .map((event) => repository.eventById(event.id)!)
            .toList(growable: false);
      });

  CashFlowEvent updateInvestmentReturn({
    required String investmentId,
    required Money expectedAmount,
    required DateTime expectedDate,
  }) => repository.database.transaction(() {
    _nonNegative(expectedAmount, 'expectedAmount');
    final current = _investment(investmentId);
    final returnEvent = repository.eventById('$investmentId-return');
    if (returnEvent?.status == CashFlowStatus.settled) {
      throw StateError('Settled investment returns cannot be changed');
    }
    final updated = Investment(
      id: current.id,
      name: current.name,
      principal: current.principal,
      investmentDate: current.investmentDate,
      expectedReturn: expectedAmount,
      expectedReturnDate: expectedDate,
    );
    repository.saveInvestment(updated);
    final event = CashFlowEvent(
      id: '$investmentId-return',
      name: '${current.name} return',
      effectiveDate: expectedDate,
      expectedAmount: expectedAmount,
    );
    repository.saveEvent(event, action: 'investment_return_updated');
    _saveInvestmentReminder(updated, event.id);
    return event;
  });

  List<CashFlowEvent> recordInvestmentReturn({
    required String investmentId,
    required Money received,
    DateTime? remainingDate,
  }) => repository.database.transaction(() {
    final investment = _investment(investmentId);
    if (!investment.hasReturnPlan) {
      throw StateError('Investment has no return plan');
    }
    final currentReturn = _event('$investmentId-return');
    if (currentReturn.status == CashFlowStatus.settled) {
      throw StateError('Investment return is already settled');
    }
    final events = investment.recordReturn(
      received: received,
      remainingDate: remainingDate,
    );
    repository.deleteReminder('$investmentId-return-reminder');
    for (final event in events) {
      repository.saveEvent(event, action: 'investment_return_recorded');
      _syncCashPosting(event);
    }
    if (events.length > 1) {
      repository.saveReminder(
        Reminder(
          id: '$investmentId-return-reminder',
          title: '确认 ${investment.name} 剩余资金回流',
          dueDate: events.last.effectiveDate,
          relatedId: events.last.id,
        ),
      );
    }
    return events;
  });

  CashFlowEvent? recordBalanceAdjustment({
    required String adjustmentId,
    required String accountId,
    required Money actualBalance,
    required DateTime at,
  }) => repository.database.transaction(() {
    final current = repository.accountBalance(accountId);
    if (current == null) throw StateError('Account not found: $accountId');
    final difference = actualBalance - current;
    if (difference == Money.zero) return null;

    repository.updateAccountBalance(accountId, actualBalance);
    final event = CashFlowEvent(
      id: adjustmentId,
      name: 'Balance adjustment',
      effectiveDate: at,
      expectedAmount: difference,
      actualAmount: difference,
    );
    repository.saveEvent(event, action: 'balance_adjusted');
    repository.saveCashPosting(
      eventId: event.id,
      accountId: accountId,
      amount: difference,
    );
    return event;
  });

  CashflowAnalysis analyze({
    required DateTime from,
    required DateTime through,
    Money minimumCashFloor = Money.zero,
    Money deployment = Money.zero,
  }) {
    ensureCreditCardForecast(from: from, through: through);
    final currentCash = repository.totalCash;
    final futureEvents = repository.events.where(
      (event) => event.status != CashFlowStatus.settled,
    );
    final forecast = const CashFlowEngine().forecast(
      currentCash: currentCash,
      events: futureEvents,
      from: from,
      through: through,
    );
    return CashflowAnalysis(
      currentCash: currentCash,
      forecast: forecast,
      deployableCapital: const LiquidityEngine().deployableCapital(
        currentCash: currentCash,
        events: futureEvents,
        from: from,
        through: through,
        minimumCashFloor: minimumCashFloor,
      ),
      requiredReturnSchedule: const LiquidityEngine().requiredReturnSchedule(
        currentCash: currentCash,
        deployment: deployment,
        events: futureEvents,
        from: from,
        through: through,
        minimumCashFloor: minimumCashFloor,
      ),
    );
  }

  CashFlowEvent _updateEvent(
    String eventId, {
    required String action,
    required CashFlowEvent Function(CashFlowEvent) update,
  }) => repository.database.transaction(() {
    final current = _event(eventId);
    if (current.status == CashFlowStatus.settled) {
      throw StateError('Settled events cannot be changed');
    }
    final updated = update(current);
    repository.saveEvent(updated, action: action);
    return updated;
  });

  CashFlowEvent _event(String id) {
    final event = repository.eventById(id);
    if (event == null) throw StateError('Event not found: $id');
    return event;
  }

  Investment _investment(String id) {
    final investment = repository.investmentById(id);
    if (investment == null) throw StateError('Investment not found: $id');
    return investment;
  }

  void _saveInvestmentReminder(Investment investment, String eventId) {
    if (!investment.hasReturnPlan) return;
    repository.saveReminder(
      Reminder(
        id: '${investment.id}-return-reminder',
        title: '确认 ${investment.name} 投资回流',
        dueDate: investment.expectedReturnDate!,
        relatedId: eventId,
      ),
    );
  }

  void _saveEventReminder(
    CashFlowEvent event, {
    DateTime? dueDate,
    String? title,
  }) {
    if (event.status == CashFlowStatus.settled) {
      _deleteEventReminders(event.id);
      return;
    }
    repository.saveReminder(
      Reminder(
        id: '${event.id}-action-reminder',
        title:
            title ??
            (event.status == CashFlowStatus.confirmed
                ? '确认 ${event.name} 已实际发生'
                : '确认 ${event.name} 是否发生'),
        dueDate: dueDate ?? event.effectiveDate,
        relatedId: event.id,
      ),
    );
  }

  void _deleteEventReminders(String eventId) {
    repository
      ..deleteReminder('$eventId-action-reminder')
      ..deleteReminder('$eventId-statement-reminder');
  }

  void _deleteFutureEstimatedEvents(String idPrefix, DateTime from) {
    for (final event in repository.events.where(
      (event) =>
          event.id.startsWith(idPrefix) &&
          !event.effectiveDate.isBefore(from) &&
          event.status == CashFlowStatus.estimated,
    )) {
      _deleteEventReminders(event.id);
      repository.deleteEvent(event.id);
    }
  }

  void _syncCashPosting(CashFlowEvent event, {String accountId = 'cash'}) {
    if (event.status != CashFlowStatus.settled) {
      _removeCashPosting(event.id);
      return;
    }

    final actual = event.actualAmount!;
    final existing = repository.cashPostingForEvent(event.id);
    if (existing != null && existing.accountId != accountId) {
      _applyAccountDelta(existing.accountId, -existing.amount);
    }
    final posted = existing?.accountId == accountId
        ? existing!.amount
        : Money.zero;
    _applyAccountDelta(accountId, actual - posted);
    repository.saveCashPosting(
      eventId: event.id,
      accountId: accountId,
      amount: actual,
    );
  }

  void _removeCashPosting(String eventId) {
    final existing = repository.cashPostingForEvent(eventId);
    if (existing == null) return;
    _applyAccountDelta(existing.accountId, -existing.amount);
    repository.deleteCashPosting(eventId);
  }

  void _applyAccountDelta(String accountId, Money delta) {
    final current = repository.accountBalance(accountId);
    if (current == null) {
      repository.saveAccount(id: accountId, name: 'Cash', balance: delta);
      return;
    }
    if (delta != Money.zero) {
      repository.updateAccountBalance(accountId, current + delta);
    }
  }
}

Money _nonNegative(Money amount, String name) {
  if (amount.minorUnits < 0) {
    throw ArgumentError.value(amount, name, 'must not be negative');
  }
  return amount;
}
