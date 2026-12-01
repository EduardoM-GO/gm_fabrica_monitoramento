final class DailyProductionAccountingModel {
  final DateTime date;
  final int grossCount;
  final int discardsCount;
  final int netCount;
  final int completedBoxes;
  final Map<String, int> netByProductId;
  final Map<String, int> discardsByProductId;
  final Map<String, int> completedBoxesByProductId;

  const DailyProductionAccountingModel({
    required this.date,
    required this.grossCount,
    required this.discardsCount,
    required this.netCount,
    required this.completedBoxes,
    this.netByProductId = const {},
    this.discardsByProductId = const {},
    this.completedBoxesByProductId = const {},
  });

  factory DailyProductionAccountingModel.zero(DateTime date) =>
      DailyProductionAccountingModel(
        date: date,
        grossCount: 0,
        discardsCount: 0,
        netCount: 0,
        completedBoxes: 0,
      );

  int netForProduct(String? productId) {
    if (productId == null || productId.isEmpty) return 0;
    return netByProductId[productId] ?? 0;
  }

  int discardsForProduct(String? productId) {
    if (productId == null || productId.isEmpty) return 0;
    return discardsByProductId[productId] ?? 0;
  }

  int completedBoxesForProduct(String? productId) {
    if (productId == null || productId.isEmpty) return 0;
    return completedBoxesByProductId[productId] ?? 0;
  }

  DailyProductionAccountingModel copyWith({
    DateTime? date,
    int? grossCount,
    int? discardsCount,
    int? netCount,
    int? completedBoxes,
    Map<String, int>? netByProductId,
    Map<String, int>? discardsByProductId,
    Map<String, int>? completedBoxesByProductId,
  }) {
    return DailyProductionAccountingModel(
      date: date ?? this.date,
      grossCount: grossCount ?? this.grossCount,
      discardsCount: discardsCount ?? this.discardsCount,
      netCount: netCount ?? this.netCount,
      completedBoxes: completedBoxes ?? this.completedBoxes,
      netByProductId: netByProductId ?? this.netByProductId,
      discardsByProductId: discardsByProductId ?? this.discardsByProductId,
      completedBoxesByProductId:
          completedBoxesByProductId ?? this.completedBoxesByProductId,
    );
  }
}

