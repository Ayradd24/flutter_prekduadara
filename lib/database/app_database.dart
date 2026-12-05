import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../services/order_state_service.dart';

part 'app_database.g.dart';

// Tabel Produk Kasir PrekDuaDara
class Products extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  IntColumn get price => integer()();
  TextColumn get category => text()();
}

@DriftDatabase(tables: [Products])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  static AppDatabase? _instance;
  static AppDatabase get instance => _instance ??= AppDatabase();

  @override
  int get schemaVersion => 1;

  // Query Tambah Produk
  Future<int> addProduct(ProductsCompanion entry) =>
      into(products).insert(entry);

  // Query Ambil Semua Produk terurut sesuai urutan penyimpanan sinkronisasi
  Future<List<Product>> getAllProducts() =>
      (select(products)..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

  // Query Ganti Seluruh Cache Produk Lokal dengan data terbaru dari server
  Future<void> replaceMenuCache(List<MenuItemData> items) async {
    await transaction(() async {
      await delete(products).go();
      if (items.isNotEmpty) {
        await batch((b) {
          b.insertAll(
            products,
            items
                .map(
                  (item) => ProductsCompanion(
                    name: Value(item.name),
                    price: Value(item.price),
                    category: Value(item.category),
                  ),
                )
                .toList(),
          );
        });
      }
    });
  }

  Future<List<MenuItemData>> getCachedMenuItems() async {
    final rows = await getAllProducts();
    return rows
        .map(
          (p) => MenuItemData(
            id: p.id.toString(),
            title: p.name,
            category: p.category,
            price: p.price,
            imageUrl: OrderStateService.inferFallbackImageForName(p.name),
          ),
        )
        .toList();
  }

  // Tidak ada seeding menu hardcode; daftar menu disinkronkan penuh dari backend MariaDB.
  Future<void> seedInitialData() async {}
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, 'db.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}

