import 'package:cashflow_manager/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('money uses minor units and events preserve lifecycle amounts', () {
    expect(const Money(12345).format(), '¥123.45');
    expect(const Money(-805).format(), '-¥8.05');

    final estimated = CashFlowEvent(
      id: 'salary',
      name: 'Salary',
      effectiveDate: DateTime.utc(2026, 9, 15),
      expectedAmount: const Money(2500000),
    );
    final confirmed = estimated.confirm(const Money(2480000));
    final settled = confirmed.settle(const Money(2453200));

    expect(estimated.status, CashFlowStatus.estimated);
    expect(confirmed.status, CashFlowStatus.confirmed);
    expect(settled.status, CashFlowStatus.settled);
    expect(settled.effectiveAmount, const Money(2453200));
    expect(settled.expectedAmount, const Money(2500000));
    expect(settled.confirmedAmount, const Money(2480000));
  });

  test('money parses decimal input without floating point', () {
    expect(Money.tryParse('12,345.67'), const Money(1234567));
    expect(Money.tryParse('-¥8.5'), const Money(-850));
    expect(Money.tryParse('1.234'), isNull);
    expect(Money.tryParse('not money'), isNull);
  });

  test('event status correction moves back one step', () {
    final estimated = CashFlowEvent(
      id: 'salary',
      name: 'Salary',
      effectiveDate: DateTime.utc(2026, 9, 15),
      expectedAmount: const Money(2500000),
    );
    final settled = estimated
        .confirm(const Money(2480000))
        .settle(const Money(2453200));

    final confirmed = settled.revertStatus();
    final revertedEstimate = confirmed.revertStatus();

    expect(confirmed.status, CashFlowStatus.confirmed);
    expect(confirmed.confirmedAmount, const Money(2480000));
    expect(confirmed.actualAmount, isNull);
    expect(revertedEstimate.status, CashFlowStatus.estimated);
    expect(revertedEstimate.expectedAmount, const Money(2500000));
    expect(() => estimated.revertStatus(), throwsStateError);
  });

  test('event revision changes only the amount for its current status', () {
    final estimated = CashFlowEvent(
      id: 'salary',
      name: 'Salary',
      effectiveDate: DateTime.utc(2026, 9, 15),
      expectedAmount: const Money(2500000),
    );
    final confirmed = estimated.confirm(const Money(2480000));
    final settled = confirmed.settle(const Money(2453200));

    final revised = settled.reviseCurrent(
      name: 'Corrected salary',
      effectiveDate: DateTime.utc(2026, 9, 16),
      amount: const Money(2460000),
    );

    expect(revised.status, CashFlowStatus.settled);
    expect(revised.name, 'Corrected salary');
    expect(revised.effectiveDate, DateTime.utc(2026, 9, 16));
    expect(revised.expectedAmount, const Money(2500000));
    expect(revised.confirmedAmount, const Money(2480000));
    expect(revised.actualAmount, const Money(2460000));
  });

  test('credit card statement maps to a future repayment event', () {
    final card = CreditCard(
      id: 'card',
      name: 'Card',
      statementDay: 18,
      paymentDay: 5,
      defaultExpectedBill: const Money(800000),
    );

    final event = card.expectedPaymentForStatement(DateTime.utc(2026, 8, 18));
    expect(event.effectiveDate, DateTime.utc(2026, 9, 5));
    expect(event.effectiveAmount, const Money(-800000));
    expect(event.status, CashFlowStatus.estimated);
    expect(
      card.nextStatementDate(DateTime.utc(2026, 8, 19)),
      DateTime.utc(2026, 9, 18),
    );
  });

  test('credit card finds a statement whose payment is still pending', () {
    final card = CreditCard(
      id: 'card',
      name: 'Card',
      statementDay: 22,
      paymentDay: 10,
      defaultExpectedBill: const Money(1200000),
    );

    expect(
      card.latestStatementAwaitingPayment(DateTime.utc(2026, 8, 27)),
      DateTime.utc(2026, 8, 22),
    );
    expect(
      card.paymentDateForStatement(DateTime.utc(2026, 8, 22)),
      DateTime.utc(2026, 9, 10),
    );
    expect(
      card.latestStatementAwaitingPayment(DateTime.utc(2026, 9, 10)),
      DateTime.utc(2026, 8, 22),
    );
    expect(
      card.latestStatementAwaitingPayment(DateTime.utc(2026, 9, 11)),
      isNull,
    );
  });

  test('income distinguishes net input from gross calculation output', () {
    final netIncome = IncomeSource(
      id: 'net-salary',
      name: 'Net salary',
      expectedAmount: const Money(2500000),
      startDate: DateTime.utc(2026, 9, 15),
      frequency: RecurrenceFrequency.monthly,
    );
    final grossIncome = IncomeSource(
      id: 'gross-salary',
      name: 'Gross salary',
      expectedAmount: const Money(3000000),
      startDate: DateTime.utc(2026, 9, 15),
      frequency: RecurrenceFrequency.monthly,
      mode: IncomeMode.gross,
      taxProfileId: 'cn-2026',
      socialInsuranceProfileId: 'shanghai',
    );

    expect(netIncome.toRule().amount, const Money(2500000));
    expect(() => grossIncome.toRule(), throwsStateError);
    expect(
      grossIncome.toRule(calculatedNetAmount: const Money(2450000)).amount,
      const Money(2450000),
    );
  });

  test(
    'investment partial return preserves actual and reschedules remainder',
    () {
      final investment = Investment(
        id: 'investment',
        name: 'Deposit',
        principal: const Money(3000000),
        investmentDate: DateTime.utc(2026, 8, 17),
        expectedReturn: const Money(3060000),
        expectedReturnDate: DateTime.utc(2026, 10, 15),
      );

      final events = investment.recordReturn(
        received: const Money(2000000),
        remainingDate: DateTime.utc(2026, 10, 30),
      );

      expect(events.first.status, CashFlowStatus.settled);
      expect(events.first.actualAmount, const Money(2000000));
      expect(events.first.expectedAmount, const Money(3060000));
      expect(events.last.status, CashFlowStatus.estimated);
      expect(events.last.expectedAmount, const Money(1060000));
    },
  );

  test('long-term investment without return plan only records principal', () {
    final investment = Investment(
      id: 'long-term',
      name: 'Index fund',
      principal: const Money(3000000),
      investmentDate: DateTime.utc(2026, 8, 17),
    );

    expect(investment.hasReturnPlan, isFalse);
    expect(investment.initialEvents, hasLength(1));
    expect(investment.initialEvents.single.status, CashFlowStatus.settled);
    expect(
      () => investment.recordReturn(received: const Money(1000000)),
      throwsStateError,
    );
  });

  test('investment identifies its contribution and return cash events', () {
    final oneTime = Investment(
      id: 'deposit',
      name: 'Deposit',
      principal: const Money(3000000),
      investmentDate: DateTime.utc(2026, 8, 17),
      expectedReturn: const Money(3060000),
      expectedReturnDate: DateTime.utc(2026, 10, 15),
    );
    final recurring = Investment(
      id: 'index-plan',
      name: 'Index plan',
      principal: const Money(100000),
      investmentDate: DateTime.utc(2026, 9, 1),
      frequency: InvestmentFrequency.monthly,
    );

    expect(oneTime.ownsContributionEvent('deposit-principal'), isTrue);
    expect(oneTime.ownsReturnEvent('deposit-return'), isTrue);
    expect(oneTime.ownsReturnEvent('deposit-return-20261030'), isTrue);
    expect(
      recurring.ownsContributionEvent('index-plan-contribution-20260901'),
      isTrue,
    );
    expect(
      recurring.ownsCashFlowEvent('index-plan-contribution-20260901'),
      isTrue,
    );
    expect(recurring.ownsCashFlowEvent('index-plan-other'), isFalse);
    expect(oneTime.ownsCashFlowEvent('other-return'), isFalse);
  });

  test('monthly investment plan generates estimated contributions', () {
    final investment = Investment(
      id: 'monthly-index',
      name: '指数基金',
      principal: const Money(100000),
      investmentDate: DateTime.utc(2027, 1, 31),
      frequency: InvestmentFrequency.monthly,
      endDate: DateTime.utc(2027, 4, 30),
    );

    final events = investment.contributionEventsThrough(
      DateTime.utc(2027, 12, 31),
    );

    expect(events.map((event) => event.effectiveDate), [
      DateTime.utc(2027, 1, 31),
      DateTime.utc(2027, 2, 28),
      DateTime.utc(2027, 3, 31),
      DateTime.utc(2027, 4, 30),
    ]);
    expect(
      events.every((event) => event.status == CashFlowStatus.estimated),
      isTrue,
    );
    expect(
      events.every((event) => event.expectedAmount == const Money(-100000)),
      isTrue,
    );
    expect(events.first.name, '指数基金 定投');
  });

  test('recurring investment cannot use one shared return plan', () {
    expect(
      () => Investment(
        id: 'invalid-plan',
        name: 'Invalid',
        principal: const Money(100000),
        investmentDate: DateTime.utc(2026, 9, 1),
        frequency: InvestmentFrequency.weekly,
        expectedReturn: const Money(120000),
        expectedReturnDate: DateTime.utc(2026, 10, 1),
      ),
      throwsArgumentError,
    );
  });

  test('daily investment can follow China A-share trading days', () {
    final investment = Investment(
      id: 'daily-index',
      name: '每日指数基金',
      principal: const Money(10000),
      investmentDate: DateTime.utc(2026, 9, 24),
      frequency: InvestmentFrequency.daily,
      endDate: DateTime.utc(2026, 9, 29),
      tradingDaysOnly: true,
    );

    final events = investment.contributionEventsThrough(
      DateTime.utc(2026, 9, 30),
    );

    expect(events.map((event) => event.effectiveDate), [
      DateTime.utc(2026, 9, 24),
      DateTime.utc(2026, 9, 28),
      DateTime.utc(2026, 9, 29),
    ]);
  });

  test('trading-day filtering is only valid for daily investments', () {
    expect(
      () => Investment(
        id: 'invalid-trading-plan',
        name: 'Invalid',
        principal: const Money(10000),
        investmentDate: DateTime.utc(2026, 9, 1),
        frequency: InvestmentFrequency.weekly,
        tradingDaysOnly: true,
      ),
      throwsArgumentError,
    );
  });

  test('stopped recurring investment generates no new contributions', () {
    final investment = Investment(
      id: 'stopped-plan',
      name: '已停止定投',
      principal: const Money(10000),
      investmentDate: DateTime.utc(2026, 9, 1),
      frequency: InvestmentFrequency.daily,
      isActive: false,
    );

    expect(
      investment.contributionEventsThrough(DateTime.utc(2026, 9, 30)),
      isEmpty,
    );
  });

  test('investment reserve period only accepts supported windows', () {
    expect(
      () => Investment(
        id: 'invalid-reserve',
        name: 'Invalid',
        principal: const Money(10000),
        investmentDate: DateTime.utc(2026, 9, 1),
        frequency: InvestmentFrequency.daily,
        reserveDays: 10,
      ),
      throwsArgumentError,
    );
  });

  test('investment generation can start from a plan revision date', () {
    final investment = Investment(
      id: 'revised-plan',
      name: '修改后定投',
      principal: const Money(10000),
      investmentDate: DateTime.utc(2026, 9, 1),
      frequency: InvestmentFrequency.daily,
      generationStartDate: DateTime.utc(2026, 9, 3),
    );

    expect(
      investment
          .contributionEventsThrough(DateTime.utc(2026, 9, 5))
          .map((event) => event.effectiveDate),
      [
        DateTime.utc(2026, 9, 3),
        DateTime.utc(2026, 9, 4),
        DateTime.utc(2026, 9, 5),
      ],
    );
  });
}
