import 'package:cashflow_manager/application/cashflow_service.dart';
import 'package:cashflow_manager/data/database/app_database.dart';
import 'package:cashflow_manager/data/repositories/cashflow_repository.dart';
import 'package:cashflow_manager/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase database;
  late CashflowRepository repository;
  late CashflowService service;

  setUp(() {
    database = AppDatabase.inMemory();
    repository = CashflowRepository(database);
    service = CashflowService(repository);
  });
  tearDown(() => database.close());

  test(
    'rules materialize idempotently without regressing confirmed events',
    () {
      final rule = CashFlowRule(
        id: 'salary',
        name: 'Salary',
        amount: const Money(2500000),
        startDate: DateTime.utc(2026, 9, 15),
        frequency: RecurrenceFrequency.monthly,
      );
      service.materializeRule(rule, through: DateTime.utc(2026, 10, 31));
      service.confirmEvent('salary-20260915', const Money(2480000));
      service.materializeRule(rule, through: DateTime.utc(2026, 10, 31));

      expect(repository.events, hasLength(2));
      expect(
        repository.eventById('salary-20260915')!.status,
        CashFlowStatus.confirmed,
      );
      expect(repository.revisionsForEvent('salary-20260915'), hasLength(2));
    },
  );

  test('editing income rebuilds only future estimated events', () {
    service.scheduleIncome(
      IncomeSource(
        id: 'salary',
        name: 'Salary',
        expectedAmount: const Money(2500000),
        startDate: DateTime.utc(2026, 8, 15),
        frequency: RecurrenceFrequency.monthly,
      ),
      through: DateTime.utc(2026, 11, 30),
    );
    service.confirmEvent('salary-20260915', const Money(2480000));

    service.updateIncome(
      IncomeSource(
        id: 'salary',
        name: 'Updated salary',
        expectedAmount: const Money(2600000),
        startDate: DateTime.utc(2026, 8, 15),
        frequency: RecurrenceFrequency.monthly,
      ),
      from: DateTime.utc(2026, 9, 1),
      through: DateTime.utc(2026, 11, 30),
    );

    expect(repository.eventById('salary-20260815')!.name, 'Salary');
    expect(
      repository.eventById('salary-20260915')!.confirmedAmount,
      const Money(2480000),
    );
    expect(repository.eventById('salary-20261015')!.name, 'Updated salary');
    expect(
      repository.eventById('salary-20261015')!.expectedAmount,
      const Money(2600000),
    );
    expect(repository.revisionsForEvent('salary-20261015'), hasLength(2));
    expect(repository.incomeSources.single.name, 'Updated salary');
  });

  test(
    'credit card moves from estimate to confirmed to settled with reminder',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      final event = service.scheduleCreditCardStatement(
        CreditCard(
          id: 'card',
          name: 'Main card',
          statementDay: 18,
          paymentDay: 5,
          defaultExpectedBill: const Money(800000),
        ),
        DateTime.utc(2026, 8, 18),
      );

      expect(event.effectiveDate, DateTime.utc(2026, 9, 5));
      expect(repository.reminders.single.dueDate, DateTime.utc(2026, 8, 18));
      service.confirmCreditCardBill(event.id, const Money(873262));
      expect(repository.reminders.single.dueDate, DateTime.utc(2026, 9, 5));
      service.scheduleCreditCardStatement(
        repository.creditCards.single,
        DateTime.utc(2026, 8, 18),
      );
      expect(repository.eventById(event.id)!.status, CashFlowStatus.confirmed);
      service.settleCreditCardPayment(event.id, const Money(872900));
      expect(repository.reminders, isEmpty);
      expect(service.currentCash, const Money(4127100));
      expect(
        repository.cashPostingForEvent(event.id)!.amount,
        const Money(-872900),
      );
      expect(
        () => service.settleCreditCardPayment(event.id, const Money(872900)),
        throwsStateError,
      );
      expect(service.currentCash, const Money(4127100));

      final saved = repository.eventById(event.id)!;
      expect(saved.expectedAmount, const Money(-800000));
      expect(saved.confirmedAmount, const Money(-873262));
      expect(saved.actualAmount, const Money(-872900));
      expect(
        repository.revisionsForEvent(event.id).map((item) => item.action),
        [
          'credit_card_estimated',
          'credit_card_confirmed',
          'credit_card_settled',
        ],
      );
    },
  );

  test('adding a credit card automatically schedules its next statement', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    final event = service.addCreditCard(
      CreditCard(
        id: 'card',
        name: 'Main card',
        statementDay: 18,
        paymentDay: 5,
        defaultExpectedBill: const Money(800000),
      ),
      from: DateTime.utc(2026, 8, 19),
    );

    expect(event.effectiveDate, DateTime.utc(2026, 10, 5));
    expect(repository.reminders.single.dueDate, DateTime.utc(2026, 9, 18));
    final analysis = service.analyze(
      from: DateTime.utc(2026, 8, 19),
      through: DateTime.utc(2026, 10, 10),
    );
    expect(
      analysis.forecast.points
          .firstWhere((point) => point.date == event.effectiveDate)
          .balance,
      const Money(4200000),
    );
  });

  test(
    'analysis backfills missing monthly card estimates after settlement',
    () {
      repository
        ..saveAccount(id: 'cash', name: 'Cash', balance: const Money(3200000))
        ..saveCreditCard(
          CreditCard(
            id: 'card',
            name: '招商银行信用卡',
            statementDay: 22,
            paymentDay: 10,
            defaultExpectedBill: const Money(1200000),
          ),
        )
        ..saveEvent(
          CashFlowEvent(
            id: 'card-20260910',
            name: '招商银行信用卡 还款',
            effectiveDate: DateTime.utc(2026, 9, 10),
            expectedAmount: const Money(-1200000),
            confirmedAmount: const Money(-2000000),
            actualAmount: const Money(-1800000),
          ),
          action: 'settled',
        );

      final analysis = service.analyze(
        from: DateTime.utc(2026, 8, 27),
        through: DateTime.utc(2026, 11, 25),
      );

      final october = repository.eventById('card-20261010')!;
      final november = repository.eventById('card-20261110')!;
      expect(october.status, CashFlowStatus.estimated);
      expect(october.expectedAmount, const Money(-1200000));
      expect(november.status, CashFlowStatus.estimated);
      final octoberIndex = analysis.forecast.points.indexWhere(
        (point) => point.date == DateTime.utc(2026, 10, 10),
      );
      expect(
        analysis.forecast.points[octoberIndex - 1].balance -
            analysis.forecast.points[octoberIndex].balance,
        const Money(1200000),
      );

      service.analyze(
        from: DateTime.utc(2026, 8, 27),
        through: DateTime.utc(2026, 11, 25),
      );
      expect(repository.revisionsForEvent(october.id), hasLength(1));
      expect(
        repository.events.where((event) => event.id.startsWith('card-')),
        hasLength(3),
      );
    },
  );

  test(
    'correcting a settled card payment applies only the cash difference',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      final event = service.addCreditCard(
        CreditCard(
          id: 'card',
          name: 'Main card',
          statementDay: 18,
          paymentDay: 5,
          defaultExpectedBill: const Money(800000),
        ),
        from: DateTime.utc(2026, 8, 19),
      );
      service.confirmCreditCardBill(event.id, const Money(805000));
      service.settleCreditCardPayment(event.id, const Money(805000));
      expect(service.currentCash, const Money(4195000));

      final corrected = service.correctSettledCreditCardPayment(
        event.id,
        const Money(900000),
      );

      expect(corrected.actualAmount, const Money(-900000));
      expect(service.currentCash, const Money(4100000));
      expect(service.latestSettledCreditCardPayment('card')!.id, event.id);
      expect(
        repository.cashPostingForEvent(event.id)!.amount,
        const Money(-900000),
      );
      expect(
        repository.revisionsForEvent(event.id).last.action,
        'credit_card_corrected',
      );
    },
  );

  test('editing a credit card replaces its upcoming estimated statement', () {
    service.addCreditCard(
      CreditCard(
        id: 'card',
        name: 'Main card',
        statementDay: 18,
        paymentDay: 5,
        defaultExpectedBill: const Money(800000),
      ),
      from: DateTime.utc(2026, 8, 1),
    );

    final updated = service.updateCreditCard(
      CreditCard(
        id: 'card',
        name: 'Travel card',
        statementDay: 20,
        paymentDay: 10,
        defaultExpectedBill: const Money(900000),
      ),
      from: DateTime.utc(2026, 8, 10),
    );

    expect(repository.eventById('card-20260905'), isNull);
    expect(repository.revisionsForEvent('card-20260905'), hasLength(1));
    expect(updated.effectiveDate, DateTime.utc(2026, 9, 10));
    expect(updated.expectedAmount, const Money(-900000));
    expect(repository.creditCards.single.name, 'Travel card');
    expect(repository.reminders.single.dueDate, DateTime.utc(2026, 8, 20));
  });

  test('long-term investment creates no fictional return or reminder', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    final events = service.createInvestment(
      Investment(
        id: 'index-fund',
        name: 'Index fund',
        principal: const Money(3000000),
        investmentDate: DateTime.utc(2026, 8, 17),
      ),
    );

    expect(events, hasLength(1));
    expect(repository.eventById('index-fund-return'), isNull);
    expect(repository.reminders, isEmpty);
    expect(service.currentCash, const Money(2000000));

    service.updateInvestmentReturn(
      investmentId: 'index-fund',
      expectedAmount: const Money(3200000),
      expectedDate: DateTime.utc(2027, 8, 17),
    );

    expect(repository.eventById('index-fund-return'), isNotNull);
    expect(repository.reminders.single.dueDate, DateTime.utc(2027, 8, 17));
  });

  test('status correction appends history and restores reminder', () {
    service.createEvent(
      CashFlowEvent(
        id: 'salary',
        name: 'Salary',
        effectiveDate: DateTime.utc(2026, 9, 15),
        expectedAmount: const Money(2500000),
      ),
    );
    service.confirmEvent('salary', const Money(2480000));
    service.settleEvent('salary', const Money(2453200));
    expect(repository.reminders, isEmpty);
    expect(service.currentCash, const Money(2453200));

    final corrected = service.revertEventStatus('salary');

    expect(corrected.status, CashFlowStatus.confirmed);
    expect(service.currentCash, Money.zero);
    expect(repository.cashPostingForEvent('salary'), isNull);
    expect(repository.reminders.single.relatedId, 'salary');
    expect(repository.revisionsForEvent('salary').map((item) => item.action), [
      'manual_created',
      'confirmed',
      'settled',
      'status_reverted',
    ]);
  });

  test('settled event can be edited while preserving lifecycle history', () {
    service.createEvent(
      CashFlowEvent(
        id: 'salary',
        name: 'Salary',
        effectiveDate: DateTime.utc(2026, 8, 15),
        expectedAmount: const Money(2500000),
      ),
    );
    service.confirmEvent('salary', const Money(2480000));
    service.settleEvent('salary', const Money(2453200));
    expect(service.currentCash, const Money(2453200));

    final edited = service.editEvent(
      'salary',
      name: 'August salary',
      effectiveDate: DateTime.utc(2026, 8, 16),
      amount: const Money(2460000),
    );

    expect(edited.status, CashFlowStatus.settled);
    expect(edited.expectedAmount, const Money(2500000));
    expect(edited.confirmedAmount, const Money(2480000));
    expect(edited.actualAmount, const Money(2460000));
    expect(service.currentCash, const Money(2460000));
    expect(repository.reminders, isEmpty);
    expect(repository.revisionsForEvent('salary').map((item) => item.action), [
      'manual_created',
      'confirmed',
      'settled',
      'event_edited',
    ]);
  });

  test('legacy settled event can be posted to current cash exactly once', () {
    repository.saveAccount(
      id: 'cash',
      name: 'Cash',
      balance: const Money(5000000),
    );
    repository.saveEvent(
      CashFlowEvent(
        id: 'legacy-card',
        name: 'Legacy card payment',
        effectiveDate: DateTime.utc(2026, 8, 18),
        expectedAmount: const Money(-800000),
        confirmedAmount: const Money(-810000),
        actualAmount: const Money(-805000),
      ),
      action: 'credit_card_settled',
    );

    expect(service.isEventPosted('legacy-card'), isFalse);
    service.postSettledEvent('legacy-card');
    expect(service.currentCash, const Money(4195000));
    expect(service.isEventPosted('legacy-card'), isTrue);

    service.editEvent(
      'legacy-card',
      name: 'Corrected card payment',
      effectiveDate: DateTime.utc(2026, 8, 18),
      amount: const Money(-900000),
    );
    expect(service.currentCash, const Money(4100000));
    expect(
      repository.cashPostingForEvent('legacy-card')!.amount,
      const Money(-900000),
    );

    service.postSettledEvent('legacy-card');
    expect(service.currentCash, const Money(4100000));
  });

  test(
    'investment return is not automatic and partial receipt schedules rest',
    () {
      final investment = Investment(
        id: 'deposit',
        name: 'Deposit',
        principal: const Money(3000000),
        investmentDate: DateTime.utc(2026, 8, 17),
        expectedReturn: const Money(3060000),
        expectedReturnDate: DateTime.utc(2026, 10, 15),
      );
      service.createInvestment(investment);

      expect(
        repository.eventById('deposit-return')!.status,
        CashFlowStatus.estimated,
      );
      expect(repository.reminders.single.dueDate, DateTime.utc(2026, 10, 15));

      final events = service.recordInvestmentReturn(
        investmentId: 'deposit',
        received: const Money(2000000),
        remainingDate: DateTime.utc(2026, 10, 30),
      );
      expect(events.first.actualAmount, const Money(2000000));
      expect(events.last.expectedAmount, const Money(1060000));
      expect(repository.reminders.single.dueDate, DateTime.utc(2026, 10, 30));
      expect(repository.reminders.single.relatedId, events.last.id);
      expect(service.currentCash, const Money(-1000000));
    },
  );

  test(
    'delayed investment return updates source, event, reminder, and history',
    () {
      service.createInvestment(
        Investment(
          id: 'deposit',
          name: 'Deposit',
          principal: const Money(3000000),
          investmentDate: DateTime.utc(2026, 8, 17),
          expectedReturn: const Money(3060000),
          expectedReturnDate: DateTime.utc(2026, 10, 15),
        ),
      );

      service.updateInvestmentReturn(
        investmentId: 'deposit',
        expectedAmount: const Money(3070000),
        expectedDate: DateTime.utc(2026, 10, 30),
      );

      expect(
        repository.investmentById('deposit')!.expectedReturn,
        const Money(3070000),
      );
      expect(
        repository.eventById('deposit-return')!.effectiveDate,
        DateTime.utc(2026, 10, 30),
      );
      expect(repository.reminders.single.dueDate, DateTime.utc(2026, 10, 30));
      expect(repository.revisionsForEvent('deposit-return'), hasLength(2));
    },
  );

  test(
    'balance adjustment updates current cash without double-counting it',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      final adjustment = service.recordBalanceAdjustment(
        adjustmentId: 'adjustment-1',
        accountId: 'cash',
        actualBalance: const Money(4800000),
        at: DateTime.utc(2026, 8, 19),
      );

      expect(adjustment!.actualAmount, const Money(-200000));
      final analysis = service.analyze(
        from: DateTime.utc(2026, 8, 19),
        through: DateTime.utc(2026, 8, 20),
      );
      expect(analysis.currentCash, const Money(4800000));
      expect(analysis.forecast.points.first.balance, const Money(4800000));
    },
  );

  test(
    'analysis combines repository data into forecast and liquidity output',
    () {
      repository.saveAccount(
        id: 'cash',
        name: 'Cash',
        balance: const Money(5000000),
      );
      repository.saveEvent(
        CashFlowEvent(
          id: 'outflow-1',
          name: 'Outflow 1',
          effectiveDate: DateTime.utc(2026, 9, 25),
          expectedAmount: const Money(-800000),
        ),
      );
      repository.saveEvent(
        CashFlowEvent(
          id: 'outflow-2',
          name: 'Outflow 2',
          effectiveDate: DateTime.utc(2026, 10, 5),
          expectedAmount: const Money(-700000),
        ),
      );

      final analysis = service.analyze(
        from: DateTime.utc(2026, 8, 19),
        through: DateTime.utc(2026, 10, 31),
        deployment: const Money(5000000),
      );
      expect(analysis.forecast.minimumBalance, const Money(3500000));
      expect(analysis.deployableCapital, const Money(3500000));
      expect(
        analysis.requiredReturnSchedule.map((item) => item.cumulativeReturn),
        [const Money(800000), const Money(1500000)],
      );
    },
  );
}
