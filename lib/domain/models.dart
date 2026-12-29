import 'china_trading_calendar.dart';

enum CashFlowStatus { estimated, confirmed, settled }

enum RecurrenceFrequency { once, monthly, yearly }

enum InvestmentFrequency { once, daily, weekly, monthly, yearly }

enum IncomeMode { net, gross }

DateTime dateOnly(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);

DateTime clampedDate(int year, int month, int day) {
  final lastDay = DateTime.utc(year, month + 1, 0).day;
  return DateTime.utc(year, month, day > lastDay ? lastDay : day);
}

class Money implements Comparable<Money> {
  const Money(this.minorUnits);

  static const zero = Money(0);

  static Money? tryParse(String input) {
    final value = input.trim().replaceAll(',', '').replaceAll('¥', '');
    final match = RegExp(r'^([+-]?)(\d+)(?:\.(\d{1,2}))?$').firstMatch(value);
    if (match == null) return null;
    final whole = int.parse(match.group(2)!);
    final fraction = (match.group(3) ?? '').padRight(2, '0');
    final minorUnits =
        whole * 100 + (fraction.isEmpty ? 0 : int.parse(fraction));
    return Money(match.group(1) == '-' ? -minorUnits : minorUnits);
  }

  final int minorUnits;

  Money operator +(Money other) => Money(minorUnits + other.minorUnits);

  Money operator -(Money other) => Money(minorUnits - other.minorUnits);

  Money operator -() => Money(-minorUnits);

  String format({String symbol = '¥'}) {
    final absolute = minorUnits.abs();
    final amount =
        '${absolute ~/ 100}.${(absolute % 100).toString().padLeft(2, '0')}';
    return minorUnits < 0 ? '-$symbol$amount' : '$symbol$amount';
  }

  @override
  int compareTo(Money other) => minorUnits.compareTo(other.minorUnits);

  @override
  bool operator ==(Object other) =>
      other is Money && other.minorUnits == minorUnits;

  @override
  int get hashCode => minorUnits.hashCode;

  @override
  String toString() => format();
}

class CashFlowEvent {
  const CashFlowEvent({
    required this.id,
    required this.name,
    required this.effectiveDate,
    required this.expectedAmount,
    this.confirmedAmount,
    this.actualAmount,
  });

  final String id;
  final String name;
  final DateTime effectiveDate;
  final Money expectedAmount;
  final Money? confirmedAmount;
  final Money? actualAmount;

  Money get effectiveAmount =>
      actualAmount ?? confirmedAmount ?? expectedAmount;

  CashFlowStatus get status => actualAmount != null
      ? CashFlowStatus.settled
      : confirmedAmount != null
      ? CashFlowStatus.confirmed
      : CashFlowStatus.estimated;

  CashFlowEvent confirm(Money amount) => CashFlowEvent(
    id: id,
    name: name,
    effectiveDate: effectiveDate,
    expectedAmount: expectedAmount,
    confirmedAmount: amount,
    actualAmount: actualAmount,
  );

  CashFlowEvent settle(Money amount) => CashFlowEvent(
    id: id,
    name: name,
    effectiveDate: effectiveDate,
    expectedAmount: expectedAmount,
    confirmedAmount: confirmedAmount,
    actualAmount: amount,
  );

  CashFlowEvent reviseCurrent({
    required String name,
    required DateTime effectiveDate,
    required Money amount,
  }) => switch (status) {
    CashFlowStatus.estimated => CashFlowEvent(
      id: id,
      name: name,
      effectiveDate: effectiveDate,
      expectedAmount: amount,
    ),
    CashFlowStatus.confirmed => CashFlowEvent(
      id: id,
      name: name,
      effectiveDate: effectiveDate,
      expectedAmount: expectedAmount,
      confirmedAmount: amount,
    ),
    CashFlowStatus.settled => CashFlowEvent(
      id: id,
      name: name,
      effectiveDate: effectiveDate,
      expectedAmount: expectedAmount,
      confirmedAmount: confirmedAmount,
      actualAmount: amount,
    ),
  };

  CashFlowEvent revertStatus() => switch (status) {
    CashFlowStatus.estimated => throw StateError(
      'Estimated events cannot be reverted',
    ),
    CashFlowStatus.confirmed => CashFlowEvent(
      id: id,
      name: name,
      effectiveDate: effectiveDate,
      expectedAmount: expectedAmount,
    ),
    CashFlowStatus.settled => CashFlowEvent(
      id: id,
      name: name,
      effectiveDate: effectiveDate,
      expectedAmount: expectedAmount,
      confirmedAmount: confirmedAmount ?? actualAmount,
    ),
  };
}

class CashFlowEventRevision {
  const CashFlowEventRevision({
    required this.revisionId,
    required this.changedAt,
    required this.action,
    required this.event,
  });

  final int revisionId;
  final DateTime changedAt;
  final String action;
  final CashFlowEvent event;
}

class CashFlowRule {
  CashFlowRule({
    required this.id,
    required this.name,
    required this.amount,
    required this.startDate,
    required this.frequency,
    this.endDate,
  }) {
    if (endDate != null && dateOnly(endDate!).isBefore(dateOnly(startDate))) {
      throw ArgumentError.value(
        endDate,
        'endDate',
        'must not precede startDate',
      );
    }
  }

  final String id;
  final String name;
  final Money amount;
  final DateTime startDate;
  final DateTime? endDate;
  final RecurrenceFrequency frequency;
}

class CreditCard {
  CreditCard({
    required this.id,
    required this.name,
    required this.statementDay,
    required this.paymentDay,
    required this.defaultExpectedBill,
  }) {
    if (statementDay < 1 || statementDay > 31) {
      throw ArgumentError.value(statementDay, 'statementDay', 'must be 1-31');
    }
    if (paymentDay < 1 || paymentDay > 31) {
      throw ArgumentError.value(paymentDay, 'paymentDay', 'must be 1-31');
    }
    if (defaultExpectedBill.minorUnits < 0) {
      throw ArgumentError.value(
        defaultExpectedBill,
        'defaultExpectedBill',
        'must not be negative',
      );
    }
  }

  final String id;
  final String name;
  final int statementDay;
  final int paymentDay;
  final Money defaultExpectedBill;

  DateTime paymentDateForStatement(DateTime statementDate) {
    final statement = dateOnly(statementDate);
    final monthOffset = paymentDay <= statementDay ? 1 : 0;
    return clampedDate(
      statement.year,
      statement.month + monthOffset,
      paymentDay,
    );
  }

  CashFlowEvent expectedPaymentForStatement(DateTime statementDate) {
    final paymentDate = paymentDateForStatement(statementDate);
    return CashFlowEvent(
      id: '$id-${_dateKey(paymentDate)}',
      name: '$name 还款',
      effectiveDate: paymentDate,
      expectedAmount: -defaultExpectedBill,
    );
  }

  DateTime? latestStatementAwaitingPayment(DateTime on) {
    final today = dateOnly(on);
    final thisMonthStatement = clampedDate(
      today.year,
      today.month,
      statementDay,
    );
    final latestStatement = thisMonthStatement.isAfter(today)
        ? clampedDate(today.year, today.month - 1, statementDay)
        : thisMonthStatement;
    final paymentDate = paymentDateForStatement(latestStatement);
    return paymentDate.isBefore(today) ? null : latestStatement;
  }

  DateTime nextStatementDate(DateTime from) {
    final start = dateOnly(from);
    final thisMonth = clampedDate(start.year, start.month, statementDay);
    return thisMonth.isBefore(start)
        ? clampedDate(start.year, start.month + 1, statementDay)
        : thisMonth;
  }
}

class IncomeSource {
  const IncomeSource({
    required this.id,
    required this.name,
    required this.expectedAmount,
    required this.startDate,
    required this.frequency,
    this.mode = IncomeMode.net,
    this.taxProfileId,
    this.socialInsuranceProfileId,
  });

  final String id;
  final String name;
  final Money expectedAmount;
  final DateTime startDate;
  final RecurrenceFrequency frequency;
  final IncomeMode mode;
  final String? taxProfileId;
  final String? socialInsuranceProfileId;

  CashFlowRule toRule({Money? calculatedNetAmount}) {
    if (mode == IncomeMode.gross && calculatedNetAmount == null) {
      throw StateError('Gross income requires a calculated net amount');
    }
    return CashFlowRule(
      id: id,
      name: name,
      amount: calculatedNetAmount ?? expectedAmount,
      startDate: startDate,
      frequency: frequency,
    );
  }
}

class Investment {
  Investment({
    required this.id,
    required this.name,
    required this.principal,
    required this.investmentDate,
    this.expectedReturn,
    this.expectedReturnDate,
    this.frequency = InvestmentFrequency.once,
    this.endDate,
    this.tradingDaysOnly = false,
    this.isActive = true,
    this.reserveDays = 14,
    this.autoConfirm = false,
    this.generationStartDate,
  }) {
    if (principal.minorUnits <= 0) {
      throw ArgumentError.value(principal, 'principal', 'must be positive');
    }
    if ((expectedReturn == null) != (expectedReturnDate == null)) {
      throw ArgumentError(
        'Expected return amount and date must both be set or both be omitted',
      );
    }
    if (expectedReturn != null && expectedReturn!.minorUnits < 0) {
      throw ArgumentError.value(
        expectedReturn,
        'expectedReturn',
        'must not be negative',
      );
    }
    if (frequency != InvestmentFrequency.once && expectedReturn != null) {
      throw ArgumentError('Recurring investments cannot have one return plan');
    }
    if (endDate != null &&
        dateOnly(endDate!).isBefore(dateOnly(investmentDate))) {
      throw ArgumentError.value(
        endDate,
        'endDate',
        'must not precede investmentDate',
      );
    }
    if (tradingDaysOnly && frequency != InvestmentFrequency.daily) {
      throw ArgumentError(
        'Trading-day filtering is only valid for daily investments',
      );
    }
    if (!const {7, 14, 30}.contains(reserveDays)) {
      throw ArgumentError.value(
        reserveDays,
        'reserveDays',
        'must be 7, 14, or 30',
      );
    }
  }

  final String id;
  final String name;
  final Money principal;
  final DateTime investmentDate;
  final Money? expectedReturn;
  final DateTime? expectedReturnDate;
  final InvestmentFrequency frequency;
  final DateTime? endDate;
  final bool tradingDaysOnly;
  final bool isActive;
  final int reserveDays;
  final bool autoConfirm;
  final DateTime? generationStartDate;

  bool get hasReturnPlan =>
      expectedReturn != null && expectedReturnDate != null;

  bool get isRecurring => frequency != InvestmentFrequency.once;

  bool ownsContributionEvent(String eventId) => isRecurring
      ? eventId.startsWith('$id-contribution-')
      : eventId == '$id-principal';

  bool ownsReturnEvent(String eventId) =>
      eventId == '$id-return' || eventId.startsWith('$id-return-');

  bool ownsCashFlowEvent(String eventId) =>
      ownsContributionEvent(eventId) || ownsReturnEvent(eventId);

  List<CashFlowEvent> get initialEvents => [
    ...contributionEventsThrough(investmentDate),
    if (hasReturnPlan)
      CashFlowEvent(
        id: '$id-return',
        name: '$name return',
        effectiveDate: expectedReturnDate!,
        expectedAmount: expectedReturn!,
      ),
  ];

  List<CashFlowEvent> contributionEventsThrough(
    DateTime through, {
    ChinaTradingCalendar tradingCalendar = const ChinaTradingCalendar(),
  }) {
    if (isRecurring && !isActive) return const [];
    final start = dateOnly(investmentDate);
    final horizon = dateOnly(through);
    final configuredEnd = endDate == null ? horizon : dateOnly(endDate!);
    final lastDate = configuredEnd.isBefore(horizon) ? configuredEnd : horizon;
    if (lastDate.isBefore(start)) return const [];

    final dates = switch (frequency) {
      InvestmentFrequency.once => [start],
      InvestmentFrequency.daily => _dailyDates(start, lastDate),
      InvestmentFrequency.weekly => _weeklyDates(start, lastDate),
      InvestmentFrequency.monthly => _investmentMonthlyDates(start, lastDate),
      InvestmentFrequency.yearly => _investmentYearlyDates(start, lastDate),
    };
    final generatedDates = tradingDaysOnly
        ? dates.where(tradingCalendar.isTradingDay)
        : dates;
    final contributionDates = generationStartDate == null
        ? generatedDates
        : generatedDates.where(
            (date) => !date.isBefore(dateOnly(generationStartDate!)),
          );
    return List.unmodifiable(
      contributionDates.map(
        (date) => CashFlowEvent(
          id: frequency == InvestmentFrequency.once
              ? '$id-principal'
              : '$id-contribution-${_investmentDateKey(date)}',
          name: frequency == InvestmentFrequency.once
              ? '$name principal'
              : '$name 定投',
          effectiveDate: date,
          expectedAmount: -principal,
          actualAmount: frequency == InvestmentFrequency.once
              ? -principal
              : null,
        ),
      ),
    );
  }

  List<CashFlowEvent> recordReturn({
    required Money received,
    DateTime? remainingDate,
  }) {
    if (!hasReturnPlan) {
      throw StateError('Investment has no return plan');
    }
    final plannedReturn = expectedReturn!;
    final plannedDate = expectedReturnDate!;
    if (received.minorUnits < 0 ||
        received.minorUnits > plannedReturn.minorUnits) {
      throw ArgumentError.value(
        received,
        'received',
        'must be between zero and expected return',
      );
    }

    final settled = CashFlowEvent(
      id: '$id-return',
      name: '$name return',
      effectiveDate: plannedDate,
      expectedAmount: plannedReturn,
      actualAmount: received,
    );
    final remaining = plannedReturn - received;
    if (remaining == Money.zero) return [settled];
    if (remainingDate == null ||
        !dateOnly(remainingDate).isAfter(dateOnly(plannedDate))) {
      throw ArgumentError.value(
        remainingDate,
        'remainingDate',
        'must be after the original return date',
      );
    }

    return [
      settled,
      CashFlowEvent(
        id: '$id-return-${_dateKey(remainingDate)}',
        name: '$name remaining return',
        effectiveDate: remainingDate,
        expectedAmount: remaining,
      ),
    ];
  }
}

List<DateTime> _dailyDates(DateTime start, DateTime through) {
  final dates = <DateTime>[];
  for (
    var date = start;
    !date.isAfter(through);
    date = date.add(const Duration(days: 1))
  ) {
    dates.add(date);
  }
  return dates;
}

List<DateTime> _weeklyDates(DateTime start, DateTime through) {
  final dates = <DateTime>[];
  for (
    var date = start;
    !date.isAfter(through);
    date = date.add(const Duration(days: 7))
  ) {
    dates.add(date);
  }
  return dates;
}

List<DateTime> _investmentMonthlyDates(DateTime start, DateTime through) {
  final dates = <DateTime>[];
  for (var offset = 0; ; offset++) {
    final monthIndex = start.year * 12 + start.month - 1 + offset;
    final date = clampedDate(monthIndex ~/ 12, monthIndex % 12 + 1, start.day);
    if (date.isAfter(through)) return dates;
    dates.add(date);
  }
}

List<DateTime> _investmentYearlyDates(DateTime start, DateTime through) {
  final dates = <DateTime>[];
  for (var year = start.year; ; year++) {
    final date = clampedDate(year, start.month, start.day);
    if (date.isAfter(through)) return dates;
    dates.add(date);
  }
}

String _investmentDateKey(DateTime value) {
  final date = dateOnly(value);
  return '${date.year.toString().padLeft(4, '0')}'
      '${date.month.toString().padLeft(2, '0')}'
      '${date.day.toString().padLeft(2, '0')}';
}

class Reminder {
  const Reminder({
    required this.id,
    required this.title,
    required this.dueDate,
    required this.relatedId,
  });

  final String id;
  final String title;
  final DateTime dueDate;
  final String relatedId;
}

String _dateKey(DateTime value) {
  final date = dateOnly(value);
  return '${date.year.toString().padLeft(4, '0')}'
      '${date.month.toString().padLeft(2, '0')}'
      '${date.day.toString().padLeft(2, '0')}';
}
