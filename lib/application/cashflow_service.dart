import '../data/repositories/cashflow_repository.dart';
import '../domain/engines.dart';
import '../domain/models.dart';

class CashflowAnalysis {
  const CashflowAnalysis({
    required this.currentCash,
    required this.forecast,
    required this.deployableCapital,
    required this.investmentReserve,
    required this.temporaryDeployableCapital,
    required this.requiredReturnSchedule,
  });

  final Money currentCash;
  final CashFlowForecast forecast;
  final Money deployableCapital;
  final Money investmentReserve;
  final Money temporaryDeployableCapital;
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

  CashFlowEvent? eventById(String eventId) => repository.eventById(eventId);

  bool isCreditCardEvent(String eventId) => repository
      .revisionsForEvent(eventId)
      .any((revision) => revision.action.startsWith('credit_card_'));

  bool isInvestmentContributionEvent(String eventId) => repository.investments
      .any((investment) => investment.ownsContributionEvent(eventId));

  bool isInvestmentEvent(String eventId) => repository.investments.any(
    (investment) => investment.ownsCashFlowEvent(eventId),
  );

  List<Reminder> dueReminders(DateTime asOf) =>
      repository.database.transaction(() {
        final eventsById = {
          for (final event in repository.events) event.id: event,
        };
        for (final reminder in repository.reminders) {
          final event = eventsById[reminder.relatedId];
          if (event == null || event.status == CashFlowStatus.settled) {
            repository.deleteReminder(reminder.id);
          }
        }
        final today = dateOnly(asOf);
        return repository.reminders
            .where((reminder) => !reminder.dueDate.isAfter(today))
            .toList(growable: false);
      });

  void clearAllData() => repository.clearAllData();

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

  void deleteIncome(String incomeId, {required DateTime from}) =>
      repository.database.transaction(() {
        final exists = repository.incomeSources.any(
          (income) => income.id == incomeId,
        );
        if (!exists) throw StateError('Income source not found: $incomeId');
        _deleteFutureEstimatedEvents('$incomeId-', dateOnly(from));
        repository
          ..deleteRule(incomeId)
          ..deleteIncome(incomeId);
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

  CashFlowEvent addCreditCard(
    CreditCard card, {
    required DateTime from,
    Money? currentBillAmount,
    bool? currentBillPaid,
  }) => repository.database.transaction(() {
    if ((currentBillAmount == null) != (currentBillPaid == null)) {
      throw ArgumentError(
        'currentBillAmount and currentBillPaid must be provided together',
      );
    }
    final currentStatement = card.latestStatementAwaitingPayment(from);
    if (currentStatement == null && currentBillAmount != null) {
      throw ArgumentError('There is no current statement awaiting payment');
    }

    final event = scheduleCreditCardStatement(
      card,
      currentStatement ?? card.nextStatementDate(from),
    );
    if (currentBillAmount == null) return event;

    final confirmed = confirmCreditCardBill(event.id, currentBillAmount);
    return currentBillPaid!
        ? settleCreditCardPayment(event.id, currentBillAmount)
        : confirmed;
  });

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
      var statementDate =
          card.latestStatementAwaitingPayment(firstDate) ??
          card.nextStatementDate(firstDate);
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

  void deleteCreditCard(String cardId, {required DateTime from}) =>
      repository.database.transaction(() {
        final exists = repository.creditCards.any((card) => card.id == cardId);
        if (!exists) throw StateError('Credit card not found: $cardId');
        final firstDate = dateOnly(from);
        final unissuedEventIds = repository.reminders
            .where(
              (reminder) =>
                  reminder.relatedId.startsWith('$cardId-') &&
                  reminder.dueDate.isAfter(firstDate),
            )
            .map((reminder) => reminder.relatedId)
            .toSet();
        for (final event in repository.events.where(
          (event) =>
              unissuedEventIds.contains(event.id) &&
              event.status == CashFlowStatus.estimated,
        )) {
          _deleteEventReminders(event.id);
          repository.deleteEvent(event.id);
        }
        repository.deleteCreditCard(cardId);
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

  CashFlowEvent confirmEvent(String eventId, Money amount) {
    if (isInvestmentContributionEvent(eventId)) {
      final investedAmount = amount.minorUnits < 0 ? -amount : amount;
      return completeInvestmentContribution(eventId, investedAmount);
    }
    return repository.database.transaction(() {
      final updated = _updateEvent(
        eventId,
        action: 'confirmed',
        update: (event) => event.confirm(amount),
      );
      _saveEventReminder(updated);
      return updated;
    });
  }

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

  CashFlowEvent completeInvestmentContribution(
    String eventId,
    Money investedAmount,
  ) => repository.database.transaction(() {
    if (!isInvestmentContributionEvent(eventId)) {
      throw StateError('Event is not an investment contribution');
    }
    final current = _event(eventId);
    if (current.status == CashFlowStatus.settled) {
      throw StateError('Investment contribution is already completed');
    }
    final updated = current.settle(
      -_nonNegative(investedAmount, 'investedAmount'),
    );
    repository.saveEvent(
      updated,
      action: current.status == CashFlowStatus.confirmed
          ? 'investment_legacy_confirmation_completed'
          : 'investment_contribution_completed',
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
        final reverted =
            isInvestmentContributionEvent(eventId) &&
                current.status == CashFlowStatus.settled
            ? CashFlowEvent(
                id: current.id,
                name: current.name,
                effectiveDate: current.effectiveDate,
                expectedAmount: current.expectedAmount,
              )
            : current.revertStatus();
        repository.saveEvent(reverted, action: 'status_reverted');
        _syncCashPosting(reverted);
        _saveEventReminder(reverted);
        return reverted;
      });

  List<CashFlowEvent> createInvestment(
    Investment investment, {
    DateTime? through,
    DateTime? asOf,
  }) => repository.database.transaction(() {
    final existing = repository.investmentById(investment.id);
    final saved = existing ?? investment;
    if (existing == null) {
      repository.saveInvestment(investment);
    }
    final events = saved.isRecurring
        ? saved.contributionEventsThrough(through ?? saved.investmentDate)
        : saved.initialEvents;
    for (final event in events) {
      if (repository.eventById(event.id) == null) {
        final stored = _autoCompletedContribution(saved, event, asOf);
        repository.saveEvent(
          stored,
          action: saved.isRecurring && stored.status == CashFlowStatus.settled
              ? 'investment_plan_auto_completed'
              : saved.isRecurring
              ? 'investment_plan_generated'
              : 'investment_created',
        );
        _syncCashPosting(stored);
        if (saved.isRecurring) _saveEventReminder(stored);
      }
    }
    if (saved.hasReturnPlan) {
      _saveInvestmentReminder(saved, events.last.id);
    }
    return events
        .map((event) => repository.eventById(event.id)!)
        .toList(growable: false);
  });

  List<CashFlowEvent> ensureInvestmentForecast({
    required DateTime through,
    DateTime? asOf,
  }) => repository.database.transaction(() {
    final generated = <CashFlowEvent>[];
    for (final investment in repository.investments.where(
      (investment) => investment.isRecurring && investment.isActive,
    )) {
      final events = investment.contributionEventsThrough(through);
      for (final event in events) {
        var stored = repository.eventById(event.id);
        if (stored == null) {
          repository.saveEvent(event, action: 'investment_plan_generated');
          _saveEventReminder(event);
          stored = event;
        }
        final completed = _autoCompletedContribution(investment, stored, asOf);
        if (completed.status != stored.status) {
          repository.saveEvent(
            completed,
            action: 'investment_plan_auto_completed',
          );
          _syncCashPosting(completed);
          _saveEventReminder(completed);
          stored = completed;
        }
        generated.add(stored);
      }
    }
    return List.unmodifiable(generated);
  });

  List<CashFlowEvent> updateInvestmentPlan(
    Investment investment, {
    required DateTime from,
    required DateTime through,
    DateTime? asOf,
  }) => repository.database.transaction(() {
    final current = _investment(investment.id);
    if (!current.isRecurring ||
        !current.isActive ||
        !investment.isRecurring ||
        !investment.isActive) {
      throw StateError('Only recurring investment plans can be updated');
    }

    final firstDate = dateOnly(from);
    final correctionThrough = dateOnly(asOf ?? from);
    final amountChanged = current.principal != investment.principal;
    final updatedPlan = Investment(
      id: investment.id,
      name: investment.name,
      principal: investment.principal,
      investmentDate: investment.investmentDate,
      frequency: investment.frequency,
      endDate: investment.endDate,
      tradingDaysOnly: investment.tradingDaysOnly,
      isActive: investment.isActive,
      reserveDays: investment.reserveDays,
      autoConfirm: investment.autoConfirm,
      generationStartDate: firstDate,
    );
    final generated = updatedPlan
        .contributionEventsThrough(through)
        .where((event) => !event.effectiveDate.isBefore(firstDate))
        .toList(growable: false);
    final desiredById = {for (final event in generated) event.id: event};
    final existing = repository.events
        .where(
          (event) =>
              event.id.startsWith('${investment.id}-contribution-') &&
              !event.effectiveDate.isBefore(firstDate),
        )
        .toList(growable: false);

    for (final event in existing) {
      final desired = desiredById[event.id];
      if (desired == null) {
        if (event.status == CashFlowStatus.estimated) {
          _deleteEventReminders(event.id);
          repository.deleteEvent(event.id);
        }
        continue;
      }
      if (event.status == CashFlowStatus.estimated) {
        final replacement = _autoCompletedContribution(
          updatedPlan,
          desired,
          correctionThrough,
        );
        repository.saveEvent(
          replacement,
          action: replacement.status == CashFlowStatus.settled
              ? 'investment_plan_auto_completed'
              : 'investment_plan_updated',
        );
        _syncCashPosting(replacement);
        _saveEventReminder(replacement);
      } else if (amountChanged &&
          !event.effectiveDate.isAfter(correctionThrough)) {
        final corrected = event.reviseCurrent(
          name: event.name,
          effectiveDate: event.effectiveDate,
          amount: desired.expectedAmount,
        );
        repository.saveEvent(
          corrected,
          action: 'investment_plan_amount_corrected',
        );
        _syncCashPosting(corrected);
        _saveEventReminder(corrected);
      }
    }
    repository.saveInvestment(updatedPlan);
    for (final event in generated) {
      if (repository.eventById(event.id) == null) {
        final stored = _autoCompletedContribution(
          updatedPlan,
          event,
          correctionThrough,
        );
        repository.saveEvent(
          stored,
          action: stored.status == CashFlowStatus.settled
              ? 'investment_plan_auto_completed'
              : 'investment_plan_updated',
        );
        _syncCashPosting(stored);
        _saveEventReminder(stored);
      }
    }
    return generated
        .map((event) => repository.eventById(event.id)!)
        .toList(growable: false);
  });

  void stopInvestmentPlan(String investmentId, {required DateTime from}) =>
      repository.database.transaction(() {
        final current = _investment(investmentId);
        if (!current.isRecurring || !current.isActive) {
          throw StateError('Only active recurring investment plans can stop');
        }

        _deleteFutureEstimatedEvents(
          '${current.id}-contribution-',
          dateOnly(from),
        );
        repository.saveInvestment(
          Investment(
            id: current.id,
            name: current.name,
            principal: current.principal,
            investmentDate: current.investmentDate,
            frequency: current.frequency,
            endDate: current.endDate,
            tradingDaysOnly: current.tradingDaysOnly,
            isActive: false,
            reserveDays: current.reserveDays,
            autoConfirm: current.autoConfirm,
            generationStartDate: current.generationStartDate,
          ),
        );
      });

  CashFlowEvent updateInvestmentReturn({
    required String investmentId,
    required Money expectedAmount,
    required DateTime expectedDate,
  }) => repository.database.transaction(() {
    _nonNegative(expectedAmount, 'expectedAmount');
    final current = _investment(investmentId);
    if (current.isRecurring) {
      throw StateError('Recurring investments do not have one return plan');
    }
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
      frequency: current.frequency,
      endDate: current.endDate,
      tradingDaysOnly: current.tradingDaysOnly,
      reserveDays: current.reserveDays,
      autoConfirm: current.autoConfirm,
      generationStartDate: current.generationStartDate,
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
      name: '现金余额调整',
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
    ensureInvestmentForecast(through: through, asOf: from);
    final currentCash = repository.totalCash;
    final futureEvents = repository.events.where(
      (event) => event.status != CashFlowStatus.settled,
    );
    return _buildAnalysis(
      currentCash: currentCash,
      events: futureEvents,
      from: from,
      through: through,
      minimumCashFloor: minimumCashFloor,
      deployment: deployment,
    );
  }

  CashflowAnalysis analyzeRemainingFromBalance({
    required Money balance,
    required DateTime from,
    required DateTime through,
    Money minimumCashFloor = Money.zero,
    Money? deployment,
  }) {
    ensureInvestmentForecast(through: through);
    final firstDate = dateOnly(from);
    final futureEvents = repository.events.where(
      (event) =>
          event.status != CashFlowStatus.settled &&
          event.effectiveDate.isAfter(firstDate),
    );
    return _buildAnalysis(
      currentCash: balance,
      events: futureEvents,
      from: firstDate,
      through: through,
      minimumCashFloor: minimumCashFloor,
      deployment: deployment ?? (balance.minorUnits < 0 ? Money.zero : balance),
    );
  }

  CashflowAnalysis _buildAnalysis({
    required Money currentCash,
    required Iterable<CashFlowEvent> events,
    required DateTime from,
    required DateTime through,
    required Money minimumCashFloor,
    required Money deployment,
  }) {
    final eventList = events.toList(growable: false);
    final reserveAnalysis = const InvestmentReserveEngine().analyze(
      events: eventList,
      plans: repository.investments
          .where((investment) => investment.isRecurring && investment.isActive)
          .map(
            (investment) => InvestmentReservePlan(
              eventIdPrefix: '${investment.id}-contribution-',
              reserveDays: investment.reserveDays,
            ),
          ),
      from: from,
      through: through,
    );
    final availableAfterReserve =
        currentCash.minorUnits -
        minimumCashFloor.minorUnits -
        reserveAnalysis.currentReserve.minorUnits;
    final temporaryDeployableCapital = Money(
      availableAfterReserve < 0 ? 0 : availableAfterReserve,
    );
    final effectiveDeployment =
        deployment.minorUnits > temporaryDeployableCapital.minorUnits
        ? temporaryDeployableCapital
        : deployment;
    final forecast = const CashFlowEngine().forecast(
      currentCash: currentCash,
      events: eventList,
      from: from,
      through: through,
    );
    return CashflowAnalysis(
      currentCash: currentCash,
      forecast: forecast,
      deployableCapital: const LiquidityEngine().deployableCapital(
        currentCash: currentCash,
        events: eventList,
        from: from,
        through: through,
        minimumCashFloor: minimumCashFloor,
      ),
      investmentReserve: reserveAnalysis.currentReserve,
      temporaryDeployableCapital: temporaryDeployableCapital,
      requiredReturnSchedule: const LiquidityEngine().requiredReturnSchedule(
        currentCash: currentCash,
        deployment: effectiveDeployment,
        events: reserveAnalysis.liquidityEvents,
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

  CashFlowEvent _autoCompletedContribution(
    Investment investment,
    CashFlowEvent event,
    DateTime? asOf,
  ) {
    if (!investment.autoConfirm ||
        asOf == null ||
        event.status != CashFlowStatus.estimated ||
        event.effectiveDate.isAfter(dateOnly(asOf))) {
      return event;
    }
    return event.settle(event.expectedAmount);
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
