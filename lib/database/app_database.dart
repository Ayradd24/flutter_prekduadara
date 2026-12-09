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
  IntColumn get serverId => integer().nullable()();
  TextColumn get name => text()();
  IntColumn get price => integer()();
  TextColumn get category => text()();
  TextColumn get description => text().nullable()();
  TextColumn get imageUrl => text().nullable()();
}

@DriftDatabase(tables: [Products])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  AppDatabase.forTesting(super.e);

  static AppDatabase? _instance;
  static AppDatabase get instance => _instance ??= AppDatabase();

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async {
          await m.createAll();
        },
        onUpgrade: (Migrator m, int from, int to) async {
          if (from < 2) {
            await m.addColumn(products, products.serverId);
            await m.addColumn(products, products.description);
            await m.addColumn(products, products.imageUrl);
          }
        },
      );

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
                    serverId: Value(int.tryParse(item.id.trim())),
                    name: Value(item.name),
                    price: Value(item.price),
                    category: Value(item.category),
                    description: Value(
                      item.description.trim().isNotEmpty
                          ? item.description.trim()
                          : null,
                    ),
                    imageUrl: Value(
                      item.imageUrl.trim().isNotEmpty
                          ? item.imageUrl.trim()
                          : null,
                    ),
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
    return rows.map((p) {
      final cachedImage = p.imageUrl?.trim() ?? '';
      return MenuItemData(
        id: (p.serverId ?? p.id).toString(),
        title: p.name,
        category: p.category,
        price: p.price,
        description: p.description?.trim() ?? '',
        imageUrl: cachedImage.isNotEmpty
            ? cachedImage
            : OrderStateService.inferFallbackImageForName(p.name),
      );
    }).toList();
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

