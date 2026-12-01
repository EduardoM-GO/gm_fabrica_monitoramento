import 'package:drift/drift.dart';
import 'package:gm_fabrica_monitoramento/src/data/local/tables/base_table.dart';
import 'package:gm_fabrica_monitoramento/src/data/local/tables/products_table.dart';

@DataClassName('ProductionBatch')
class ProductionBatchesTable extends BaseTable {
  TextColumn get productId => text().references(ProductsTable, #id)();

  IntColumn get initialHardwareCount => integer()();
  IntColumn get finalHardwareCount => integer().nullable()();
  IntColumn get carryOverUnits => integer().withDefault(const Constant(0))();

  DateTimeColumn get startedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get finishedAt => dateTime().nullable()();
}
