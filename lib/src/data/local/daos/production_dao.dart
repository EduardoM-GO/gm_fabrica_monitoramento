import 'package:drift/drift.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/daily_production_accounting_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/product_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/production_batch_model.dart';
import 'package:gm_fabrica_monitoramento/src/utils/generator_id.dart';
import 'package:gm_fabrica_monitoramento/src/utils/result.dart';

import '../app_database.dart';
import '../tables/production_batches_table.dart';
import '../tables/batch_adjustments_table.dart';
import '../tables/production_time_lines_table.dart';
import '../tables/products_table.dart';
import '../enum/adjustment_reason_enum.dart';
import '../enum/sync_status_enum.dart';

part 'production_dao.g.dart';

@DriftAccessor(
  tables: [
    ProductionBatchesTable,
    BatchAdjustmentsTable,
    ProductionTimeLinesTable,
    ProductsTable,
  ],
)
final class ProductionDao extends DatabaseAccessor<AppDatabase>
    with _$ProductionDaoMixin {
  ProductionDao(super.db);

  static const Set<String> _legacyMockProductIds = {
    'prod_ovo_250',
    'prod_casca_500',
    'prod_mini_100',
  };

  ProductModel _rowToProductModel(Product r) {
    final weight = r.unitWeightGrams.round() > 0
        ? r.unitWeightGrams.round()
        : ProductModel.inferWeightGramsFromName(r.name);
    final boxCap = r.defaultBoxCapacity > 0
        ? r.defaultBoxCapacity
        : (weight >= 500 ? 40 : 50);
    return ProductModel(
      id: r.id,
      name: r.name,
      category: r.category,
      eanCode: r.eanCode ?? '',
      unitWeightGrams: weight,
      defaultBoxCapacity: boxCap,
      defaultCoolingSeconds: r.defaultCoolingSeconds > 0
          ? r.defaultCoolingSeconds
          : 480,
      isActive: r.isActive,
    );
  }

  /// Retorna os produtos ativos salvos localmente (sem mocks).
  Future<Result<List<ProductModel>>> getActiveProducts() => Result.catchInAsync(
    fn: () async {
      final rows = await (select(productsTable)
            ..where(
              (p) =>
                  p.isActive.equals(true) &
                  p.id.isNotIn(_legacyMockProductIds.toList()),
            )
            ..orderBy([(p) => OrderingTerm.asc(p.name)]))
          .get();
      return rows.map(_rowToProductModel).toList();
    },
    tag: 'ProductionDao.getActiveProducts',
  );

  /// Sincroniza a lista de produtos reais recebida do Supabase (`public.products`)
  /// no SQLite local, removendo produtos mockados antigos e desativando itens que saíram do catálogo.
  Future<Result<List<ProductModel>>> syncProductsFromSupabase(
    List<ProductModel> remoteProducts,
  ) => Result.catchInAsync(
    fn: () async {
      await transaction(() async {
        // Remove qualquer mock legado que não esteja referenciado por um lote histórico
        final batches = await select(productionBatchesTable).get();
        final referencedProductIds = {for (final b in batches) b.productId};

        for (final mockId in _legacyMockProductIds) {
          if (!referencedProductIds.contains(mockId)) {
            await (delete(
              productsTable,
            )..where((p) => p.id.equals(mockId))).go();
          } else {
            await (update(
              productsTable,
            )..where((p) => p.id.equals(mockId))).write(
              const ProductsTableCompanion(isActive: Value(false)),
            );
          }
        }

        final remoteIds = {for (final p in remoteProducts) p.id};

        // Desativa produtos locais que não vieram mais como ativos no Supabase
        final allLocal = await select(productsTable).get();
        for (final local in allLocal) {
          if (!remoteIds.contains(local.id)) {
            if (!referencedProductIds.contains(local.id)) {
              await (delete(
                productsTable,
              )..where((p) => p.id.equals(local.id))).go();
            } else if (local.isActive) {
              await (update(
                productsTable,
              )..where((p) => p.id.equals(local.id))).write(
                const ProductsTableCompanion(isActive: Value(false)),
              );
            }
          }
        }

        // Faz upsert dos produtos reais vindos do Supabase
        if (remoteProducts.isNotEmpty) {
          await batch((b) {
            b.insertAllOnConflictUpdate(
              productsTable,
              remoteProducts.map(
                (p) => ProductsTableCompanion.insert(
                  id: p.id,
                  name: p.name,
                  unitWeightGrams: p.unitWeightGrams.toDouble(),
                  category: Value(p.category),
                  eanCode: Value(p.eanCode.isEmpty ? null : p.eanCode),
                  defaultBoxCapacity: Value(p.defaultBoxCapacity),
                  defaultCoolingSeconds: Value(p.defaultCoolingSeconds),
                  isActive: Value(p.isActive),
                  syncStatus: const Value(SyncStatusEnum.synced),
                ),
              ),
            );
          });
        }
      });

      final activeRes = await getActiveProducts();
      return activeRes.valueOrThrow;
    },
    tag: 'ProductionDao.syncProductsFromSupabase',
  );

  /// Inicia um novo lote de produção com a contagem atual do hardware
  Future<Result<ProductionBatchModel>> startBatch({
    required ProductModel product,
    int? currentHardwareCount,
    int carryOverUnits = 0,
  }) => Result.catchInAsync(
    fn: () async {
      // Garante que o produto exista na tabela para respeitar a Foreign Key
      await into(productsTable).insertOnConflictUpdate(
        ProductsTableCompanion.insert(
          id: product.id,
          name: product.name,
          unitWeightGrams: product.unitWeightGrams.toDouble(),
          category: Value(product.category),
          eanCode: Value(product.eanCode.isEmpty ? null : product.eanCode),
          defaultBoxCapacity: Value(product.defaultBoxCapacity),
          defaultCoolingSeconds: Value(product.defaultCoolingSeconds),
          isActive: Value(product.isActive),
        ),
      );

      // Finaliza automaticamente qualquer lote pendente anterior antes de iniciar novo
      await autoCloseExpiredBatches();

      // Se não foi passado currentHardwareCount explicitamente, busca do último lote finalizado
      int initialCount = currentHardwareCount ?? 0;
      if (currentHardwareCount == null) {
        final lastBatchResult = await getLastCompletedBatch();
        if (lastBatchResult.isOk && lastBatchResult.valueOrThrow != null) {
          initialCount = lastBatchResult.valueOrThrow!.finalHardwareCount ?? 0;
        }
      }

      final boxCap = product.defaultBoxCapacity > 0
          ? product.defaultBoxCapacity
          : 50;
      final safeCarryOver = carryOverUnits.clamp(0, boxCap > 1 ? boxCap - 1 : 0);

      final batch = ProductionBatchModel(
        product: product,
        initialQuantity: initialCount,
        actualQuantity: initialCount,
        carryOverUnits: safeCarryOver,
        startedAt: DateTime.now(),
      );

      await into(productionBatchesTable).insert(
        ProductionBatchesTableCompanion.insert(
          id: batch.id,
          productId: batch.product.id,
          initialHardwareCount: batch.initialQuantity,
          finalHardwareCount: Value(batch.actualQuantity),
          carryOverUnits: Value(batch.carryOverUnits),
          startedAt: Value(batch.startedAt),
        ),
      );

      return batch;
    },
    tag: 'ProductionDao.startBatch',
  );

  /// Retorna o último lote concluído
  Future<Result<ProductionBatch?>> getLastCompletedBatch({
    String? productId,
  }) => Result.catchInAsync(
    fn: () async {
      final query = select(productionBatchesTable)
        ..where(
          (b) =>
              b.finishedAt.isNotNull() &
              (productId != null
                  ? b.productId.equals(productId)
                  : const Constant(true)),
        )
        ..orderBy([
          (b) => OrderingTerm(
            expression: b.finishedAt,
            mode: OrderingMode.desc,
          ),
        ])
        ..limit(1);
      return await query.getSingleOrNull();
    },
    tag: 'ProductionDao.getLastCompletedBatch',
  );

  /// Calcula quantos ovos ficaram na última caixa incompleta (sobra < capacidade da caixa)
  /// do último lote encerrado do MESMO [productId], somando a sobra inicial daquele lote:
  /// `(lastBatch.carryOverUnits + netProduced) % boxCap`.
  Future<
    Result<({int carryOverUnits, String? sourceProductName, bool hasLocalHistory})>
  >
  getLastOpenBoxRemainder({
    String? productId,
    int? targetBoxCapacity,
    Map<String, int> legacyCarryOverByBatchId = const {},
  }) => Result.catchInAsync(
    fn: () async {
      if (productId == null || productId.trim().isEmpty) {
        return (
          carryOverUnits: 0,
          sourceProductName: null,
          hasLocalHistory: false,
        );
      }

      final lastBatch = (await getLastCompletedBatch(
        productId: productId,
      )).valueOrNull;

      if (lastBatch == null) {
        return (
          carryOverUnits: 0,
          sourceProductName: null,
          hasLocalHistory: false,
        );
      }

      final prodRow = await (select(
        productsTable,
      )..where((p) => p.id.equals(lastBatch.productId))).getSingleOrNull();

      final boxCap =
          targetBoxCapacity ??
          ((prodRow != null && prodRow.defaultBoxCapacity > 0)
              ? prodRow.defaultBoxCapacity
              : 50);
      if (boxCap <= 0) {
        return (
          carryOverUnits: 0,
          sourceProductName: prodRow?.name,
          hasLocalHistory: true,
        );
      }

      final endCount =
          lastBatch.finalHardwareCount ?? lastBatch.initialHardwareCount;
      final gross = (endCount - lastBatch.initialHardwareCount).clamp(
        0,
        99999999,
      );

      final adjs = await (select(
        batchAdjustmentsTable,
      )..where((a) => a.batchId.equals(lastBatch.id))).get();
      final netDelta = adjs.fold<int>(0, (sum, a) => sum + a.deltaQty);
      final netProduced = (gross + netDelta).clamp(0, 99999999);

      final persistedCarry = lastBatch.carryOverUnits > 0
          ? lastBatch.carryOverUnits
          : (legacyCarryOverByBatchId[lastBatch.id] ?? 0);
      final safeBatchCarry = persistedCarry.clamp(0, boxCap - 1);
      final remainder = (safeBatchCarry + netProduced) % boxCap;

      return (
        carryOverUnits: remainder,
        sourceProductName: prodRow?.name,
        hasLocalHistory: true,
      );
    },
    tag: 'ProductionDao.getLastOpenBoxRemainder',
  );

  /// Retorna o lote atualmente ativo com seu respectivo produto
  Future<Result<ProductionBatchModel?>> getActiveBatch() => Result.catchInAsync(
    fn: () async {
      final query = select(productionBatchesTable).join([
        innerJoin(
          productsTable,
          productsTable.id.equalsExp(productionBatchesTable.productId),
        ),
      ])
        ..where(productionBatchesTable.finishedAt.isNull())
        ..orderBy([
          OrderingTerm(
            expression: productionBatchesTable.startedAt,
            mode: OrderingMode.desc,
          ),
        ])
        ..limit(1);

      final row = await query.getSingleOrNull();
      if (row == null) {
        return null;
      }

      final batch = row.readTable(productionBatchesTable);
      final product = row.readTable(productsTable);

      // Reconcilia a última contagem gravada na timeline caso tenha ficado no meio de um flush
      final lastTimelineHit = await (select(productionTimeLinesTable)
            ..where((t) => t.batchId.equals(batch.id))
            ..orderBy([
              (t) => OrderingTerm(
                expression: t.recordedAt,
                mode: OrderingMode.desc,
              ),
            ])
            ..limit(1))
          .getSingleOrNull();

      final persistedFinal =
          batch.finalHardwareCount ?? batch.initialHardwareCount;
      final resolvedActual =
          (lastTimelineHit != null &&
              lastTimelineHit.currentHardwareCount > persistedFinal)
          ? lastTimelineHit.currentHardwareCount
          : persistedFinal;

      if (resolvedActual != batch.finalHardwareCount) {
        await updateBatchProgress(
          batchId: batch.id,
          actualHardwareCount: resolvedActual,
        );
      }

      return ProductionBatchModel(
        id: batch.id,
        product: _rowToProductModel(product),
        initialQuantity: batch.initialHardwareCount,
        actualQuantity: resolvedActual,
        carryOverUnits: batch.carryOverUnits,
        startedAt: batch.startedAt,
        finishedAt: batch.finishedAt,
      );
    },
    tag: 'ProductionDao.getActiveBatch',
  );

  /// Stream reativo para observar o lote ativo
  Stream<ProductionBatchModel?> watchActiveBatch() {
    final query = select(productionBatchesTable).join([
      innerJoin(
        productsTable,
        productsTable.id.equalsExp(productionBatchesTable.productId),
      ),
    ])
      ..where(productionBatchesTable.finishedAt.isNull())
      ..orderBy([
        OrderingTerm(
          expression: productionBatchesTable.startedAt,
          mode: OrderingMode.desc,
        ),
      ])
      ..limit(1);

    return query.watchSingleOrNull().map((row) {
      if (row == null) return null;
      final batch = row.readTable(productionBatchesTable);
      final product = row.readTable(productsTable);

      return ProductionBatchModel(
        id: batch.id,
        product: _rowToProductModel(product),
        initialQuantity: batch.initialHardwareCount,
        actualQuantity: batch.finalHardwareCount ?? batch.initialHardwareCount,
        carryOverUnits: batch.carryOverUnits,
        startedAt: batch.startedAt,
        finishedAt: batch.finishedAt,
      );
    });
  }

  /// Atualiza a sobra da 1ª caixa (`carryOverUnits`) de um lote no SQLite
  Future<Result<Unit>> updateBatchCarryOver({
    required String batchId,
    required int carryOverUnits,
  }) => Result.catchInAsync(
    fn: () async {
      await (update(
        productionBatchesTable,
      )..where((b) => b.id.equals(batchId))).write(
        ProductionBatchesTableCompanion(
          carryOverUnits: Value(carryOverUnits < 0 ? 0 : carryOverUnits),
          syncStatus: const Value(SyncStatusEnum.updating),
        ),
      );
      return unit;
    },
    tag: 'ProductionDao.updateBatchCarryOver',
  );

  /// Obtém o resumo de ajustes manuais (+ adições e - descartes) de um lote específico
  Future<Result<({int additions, int discards, int netDelta})>>
  getBatchAdjustmentsSummary(String batchId) => Result.catchInAsync(
    fn: () async {
      final adjs = await (select(
        batchAdjustmentsTable,
      )..where((a) => a.batchId.equals(batchId))).get();
      int additions = 0;
      int discards = 0;
      int netDelta = 0;
      for (final a in adjs) {
        netDelta += a.deltaQty;
        if (a.deltaQty > 0) {
          additions += a.deltaQty;
        } else if (a.deltaQty < 0) {
          discards += a.deltaQty.abs();
        }
      }
      return (additions: additions, discards: discards, netDelta: netDelta);
    },
    tag: 'ProductionDao.getBatchAdjustmentsSummary',
  );

  /// Atualiza o progresso em segundo plano (finalHardwareCount parcial) do lote ativo
  Future<Result<Unit>> updateBatchProgress({
    required String batchId,
    required int actualHardwareCount,
  }) => Result.catchInAsync(
    fn: () async {
      await (update(
        productionBatchesTable,
      )..where((b) => b.id.equals(batchId))).write(
        ProductionBatchesTableCompanion(
          finalHardwareCount: Value(actualHardwareCount),
        ),
      );
      return unit;
    },
    tag: 'ProductionDao.updateBatchProgress',
  );

  /// Fecha manualmente o lote ativo
  Future<Result<Unit>> closeBatch({
    required ProductionBatchModel batch,
    DateTime? finishedAt,
  }) => Result.catchInAsync(
    fn: () async {
      await (update(
        productionBatchesTable,
      )..where((b) => b.id.equals(batch.id))).write(
        ProductionBatchesTableCompanion(
          finalHardwareCount: Value(batch.actualQuantity),
          finishedAt: Value(finishedAt ?? DateTime.now()),
          syncStatus: const Value(SyncStatusEnum.updating),
        ),
      );
      return unit;
    },
    tag: 'ProductionDao.closeBatch',
  );

  /// Finaliza automaticamente lotes que foram deixados abertos em dias anteriores à virada de meia-noite (00:00).
  /// Encerra com a contagem do último pulso registrado até 23:59:59 daquele dia.
  Future<Result<int>> autoCloseExpiredBatches({DateTime? referenceTime}) =>
      Result.catchInAsync(
        fn: () async {
          final now = referenceTime ?? DateTime.now();
          final startOfToday = DateTime(now.year, now.month, now.day);

          final expiredBatches = await (select(productionBatchesTable)..where(
            (b) =>
                b.finishedAt.isNull() &
                b.startedAt.isSmallerThanValue(startOfToday),
          )).get();

          if (expiredBatches.isEmpty) {
            return 0;
          }

          int closedCount = 0;
          for (final batch in expiredBatches) {
            final lastHit = await (select(productionTimeLinesTable)
                  ..where((t) => t.batchId.equals(batch.id))
                  ..orderBy([
                    (t) => OrderingTerm(
                      expression: t.recordedAt,
                      mode: OrderingMode.desc,
                    ),
                  ])
                  ..limit(1))
                .getSingleOrNull();

            final endOfBatchDay = DateTime(
              batch.startedAt.year,
              batch.startedAt.month,
              batch.startedAt.day,
              23,
              59,
              59,
              999,
            );

            final finalCount =
                lastHit?.currentHardwareCount ??
                batch.finalHardwareCount ??
                batch.initialHardwareCount;

            final finishedTimestamp =
                (lastHit != null && lastHit.recordedAt.isBefore(endOfBatchDay))
                    ? lastHit.recordedAt
                    : endOfBatchDay;

            await (update(
              productionBatchesTable,
            )..where((b) => b.id.equals(batch.id))).write(
              ProductionBatchesTableCompanion(
                finalHardwareCount: Value(finalCount),
                finishedAt: Value(finishedTimestamp),
                syncStatus: const Value(SyncStatusEnum.updating),
              ),
            );

            closedCount++;
          }

          return closedCount;
        },
        tag: 'ProductionDao.autoCloseExpiredBatches',
      );

  /// Obtém a contabilidade consolidada de ovos do dia especificado (padrão: hoje):
  /// - grossCount: Total bruto contado pelo hardware no dia
  /// - discardsCount: Total de quebras e descartes no dia
  /// - netCount: Total líquido (grossCount - discardsCount)
  /// - completedBoxes: Caixas fechadas computadas
  Future<Result<DailyProductionAccountingModel>> getDailyAccounting({
    DateTime? date,
    Map<String, int> carryOverByBatchId = const {},
    String? activeBatchId,
    int activeBatchUncountedDiscardOffset = 0,
  }) => Result.catchInAsync(
    fn: () async {
      final targetDate = date ?? DateTime.now();
      final startOfDay = DateTime(
        targetDate.year,
        targetDate.month,
        targetDate.day,
      );
      final endOfDay = DateTime(
        targetDate.year,
        targetDate.month,
        targetDate.day,
        23,
        59,
        59,
        999,
      );

      final batchesQuery = select(productionBatchesTable).join([
        innerJoin(
          productsTable,
          productsTable.id.equalsExp(productionBatchesTable.productId),
        ),
      ])..where(
        productionBatchesTable.startedAt.isBiggerOrEqualValue(startOfDay) &
            productionBatchesTable.startedAt.isSmallerOrEqualValue(endOfDay),
      );

      final batchRows = await batchesQuery.get();

      int dailyGrossCount = 0;
      int completedBoxes = 0;
      final List<String> batchIds = [];

      for (final row in batchRows) {
        final b = row.readTable(productionBatchesTable);
        batchIds.add(b.id);

        final endCount = b.finalHardwareCount ?? b.initialHardwareCount;
        final batchGross = (endCount - b.initialHardwareCount).clamp(
          0,
          99999999,
        );
        dailyGrossCount += batchGross;
      }

      int dailyDiscards = 0;
      int dailyAdditions = 0;
      final Map<String, int> netDeltaByBatch = {};
      final Map<String, int> discardsByBatch = {};
      if (batchIds.isNotEmpty) {
        final adjustments = await (select(batchAdjustmentsTable)..where(
          (a) =>
              a.batchId.isIn(batchIds) |
              (a.createdAt.isBiggerOrEqualValue(startOfDay) &
                  a.createdAt.isSmallerOrEqualValue(endOfDay)),
        )).get();

        for (final adj in adjustments) {
          netDeltaByBatch[adj.batchId] =
              (netDeltaByBatch[adj.batchId] ?? 0) + adj.deltaQty;
          if (adj.deltaQty < 0) {
            final absDisc = adj.deltaQty.abs();
            dailyDiscards += absDisc;
            discardsByBatch[adj.batchId] =
                (discardsByBatch[adj.batchId] ?? 0) + absDisc;
          } else if (adj.deltaQty > 0) {
            dailyAdditions += adj.deltaQty;
          }
        }
      }

      final Map<String, int> netByProductId = {};
      final Map<String, int> discardsByProductId = {};
      final Map<String, int> completedBoxesByProductId = {};

      for (final row in batchRows) {
        final b = row.readTable(productionBatchesTable);
        final p = row.readTable(productsTable);
        final endCount = b.finalHardwareCount ?? b.initialHardwareCount;
        final batchGross = (endCount - b.initialHardwareCount).clamp(
          0,
          99999999,
        );
        final extraOffset =
            (activeBatchId != null && b.id == activeBatchId)
                ? activeBatchUncountedDiscardOffset
                : 0;
        final batchNet =
            (batchGross + (netDeltaByBatch[b.id] ?? 0) + extraOffset).clamp(
              0,
              99999999,
            );
        final boxCap = p.defaultBoxCapacity > 0
            ? p.defaultBoxCapacity
            : (p.unitWeightGrams >= 500 ? 40 : 50);
        final rawCarry = carryOverByBatchId[b.id] ?? b.carryOverUnits;
        final carryOver = rawCarry.clamp(0, boxCap - 1);
        final batchBoxes = (batchNet + carryOver) ~/ boxCap;
        completedBoxes += batchBoxes;

        netByProductId[p.id] = (netByProductId[p.id] ?? 0) + batchNet;
        discardsByProductId[p.id] =
            (discardsByProductId[p.id] ?? 0) + (discardsByBatch[b.id] ?? 0);
        completedBoxesByProductId[p.id] =
            (completedBoxesByProductId[p.id] ?? 0) + batchBoxes;
      }

      final totalGross = dailyGrossCount + dailyAdditions;
      final netCount = (totalGross - dailyDiscards).clamp(0, 99999999);

      return DailyProductionAccountingModel(
        date: targetDate,
        grossCount: totalGross,
        discardsCount: dailyDiscards,
        netCount: netCount,
        completedBoxes: completedBoxes,
        netByProductId: netByProductId,
        discardsByProductId: discardsByProductId,
        completedBoxesByProductId: completedBoxesByProductId,
      );
    },
    tag: 'ProductionDao.getDailyAccounting',
  );

  /// Registra múltiplos pulsos de timeline em lote (Batch insert)
  Future<Result<Unit>> batchLogTimelineHits(
    List<({String batchId, int hardwareCount, DateTime timestamp})> hits,
  ) => Result.catchInAsync(
    fn: () async {
      if (hits.isEmpty) return unit;

      await batch((batchOp) {
        batchOp.insertAll(
          productionTimeLinesTable,
          hits.map(
            (h) => ProductionTimeLinesTableCompanion.insert(
              id: GeneratorId.getid(),
              batchId: h.batchId,
              currentHardwareCount: h.hardwareCount,
              recordedAt: Value(h.timestamp),
            ),
          ),
        );
      });
      return unit;
    },
    tag: 'ProductionDao.batchLogTimelineHits',
  );

  /// Registra um único pulso na timeline (usado quando não estiver em buffer)
  Future<Result<Unit>> logTimelineHit({
    required String batchId,
    required int currentHardwareCount,
    DateTime? timestamp,
  }) => Result.catchInAsync(
    fn: () async {
      await into(productionTimeLinesTable).insert(
        ProductionTimeLinesTableCompanion.insert(
          id: GeneratorId.getid(),
          batchId: batchId,
          currentHardwareCount: currentHardwareCount,
          recordedAt: Value(timestamp ?? DateTime.now()),
        ),
      );
      return unit;
    },
    tag: 'ProductionDao.logTimelineHit',
  );

  /// Registra um ajuste / descarte / quebra em um lote
  Future<Result<Unit>> addAdjustment({
    required String batchId,
    required int deltaQty,
    required AdjustmentReasonEnum reason,
    String? observation,
  }) => Result.catchInAsync(
    fn: () async {
      await into(batchAdjustmentsTable).insert(
        BatchAdjustmentsTableCompanion.insert(
          id: GeneratorId.getid(),
          batchId: batchId,
          deltaQty: deltaQty,
          reason: reason,
          observation: Value(observation),
        ),
      );
      return unit;
    },
    tag: 'ProductionDao.addAdjustment',
  );

  /// Observa o total de ajustes de um lote
  Stream<int> watchTotalAdjustments(String batchId) {
    final query = select(batchAdjustmentsTable)
      ..where((a) => a.batchId.equals(batchId));
    return query.watch().map((adjustments) {
      return adjustments.fold(0, (sum, adj) => sum + adj.deltaQty);
    });
  }

  /// Registra um snapshot de telemetria climática da sala (`room_events_table`) vinculado ao lote ativo
  Future<Result<Unit>> logRoomEvent({
    required String batchId,
    required double temperature,
    required double humidity,
    DateTime? recordedAt,
  }) => Result.catchInAsync(
    fn: () async {
      await into(attachedDatabase.roomEventsTable).insert(
        RoomEventsTableCompanion.insert(
          id: GeneratorId.getid(),
          batchId: batchId,
          temperature: temperature,
          humidity: humidity,
          recordedAt: Value(recordedAt ?? DateTime.now()),
        ),
      );
      return unit;
    },
    tag: 'ProductionDao.logRoomEvent',
  );
}
