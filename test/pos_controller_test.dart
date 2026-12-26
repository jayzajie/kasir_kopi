import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_kopi/controllers/pos_controller.dart';
import 'package:kasir_kopi/data/app_database.dart';
import 'package:kasir_kopi/models/cart_item.dart';
import 'package:kasir_kopi/models/product.dart';

void main() {
  test('payment persists customer and sale in SQLite', () async {
    final database = AppDatabase();
    await database.initialize(inMemory: true);
    addTearDown(database.close);
    final controller = PosController(database);
    await controller.load();
    expect(controller.products, isEmpty);

    await controller.addProduct(Product('Americano', 24000, 'Kopi'));
    controller.customerName = '  Budi Santoso  ';
    controller.add(CartItem(controller.products.first));

    await controller.finishPayment('Tunai');

    final time = controller.transactionTime;
    final timestamp = [
      time.day,
      time.month,
      time.year % 100,
      time.hour,
      time.minute,
    ].map((value) => value.toString().padLeft(2, '0')).join();
    expect(controller.transactionNumber, 'TRX-1$timestamp');
    expect(controller.receiptCustomerName, 'Budi Santoso');
    expect(controller.receipt, hasLength(1));
    expect(
      (await database.recentSales()).single['customer_name'],
      'Budi Santoso',
    );
    expect(controller.todayRevenue, 24000);
    expect(controller.todayTransactions, 1);

    controller.newTransaction();
    expect(controller.customerName, isEmpty);
    expect(controller.receiptCustomerName, 'Budi Santoso');
  });

  test('menu CRUD and database reset persist in SQLite', () async {
    final database = AppDatabase();
    await database.initialize(inMemory: true);
    addTearDown(database.close);
    final controller = PosController(database);
    await controller.load();

    await controller.addProduct(
      Product(
        'Latte',
        28000,
        'Kopi',
        addons: const [ProductAddon('Extra Shot', 5000)],
      ),
    );
    final product = controller.products.single;
    await controller.updateProduct(
      Product(
        'Ice Latte',
        30000,
        'Kopi',
        id: product.id,
        iceOption: 'Less Ice',
        sugarOption: 'Less Sugar',
        image: Uint8List.fromList([1, 2, 3]),
        addons: const [
          ProductAddon('Whipped Cream', 6000),
          ProductAddon('Extra Shot', 5000),
        ],
      ),
    );
    final saved = (await database.products()).single;
    expect(saved.name, 'Ice Latte');
    expect(saved.iceOption, 'Less Ice');
    expect(saved.sugarOption, 'Less Sugar');
    expect(saved.image, [1, 2, 3]);
    expect(saved.addons, hasLength(2));
    expect(saved.addons.first.name, 'Whipped Cream');
    expect(saved.addons.last.price, 5000);

    await controller.deleteProduct(product);
    expect(await database.products(), isEmpty);

    await controller.resetDatabase();
    expect(controller.products, isEmpty);
    expect(controller.orders, isEmpty);
  });

  test('availability toggle reflects in product list', () async {
    final database = AppDatabase();
    await database.initialize(inMemory: true);
    addTearDown(database.close);
    final controller = PosController(database);
    await controller.load();

    await controller.addProduct(Product('Cappuccino', 26000, 'Kopi'));
    final product = controller.products.single;
    expect(product.available, isTrue);

    await controller.setAvailability(product, false);
    expect(product.available, isFalse);
    final fromDb = (await database.products()).single;
    expect(fromDb.available, isFalse);
  });

  test('export query returns rows for date range', () async {
    final database = AppDatabase();
    await database.initialize(inMemory: true);
    addTearDown(database.close);
    final controller = PosController(database);
    await controller.load();

    await controller.addProduct(Product('Espresso', 18000, 'Kopi'));
    await controller.addProduct(Product('Croissant', 22000, 'Makanan'));
    controller.add(CartItem(controller.products.firstWhere((p) => p.name == 'Espresso')));
    controller.add(CartItem(controller.products.firstWhere((p) => p.name == 'Croissant')));
    await controller.finishPayment('QRIS');

    final now = DateTime.now();
    final rows = await controller.salesForExport(
      from: DateTime(now.year, now.month, now.day),
      to: DateTime(now.year, now.month, now.day),
    );
    expect(rows.length, 2);
    expect(rows[0]['product_name'], 'Espresso');
    expect(rows[0]['product_category'], 'Kopi');
    expect(rows[1]['product_name'], 'Croissant');
    expect(rows[1]['product_category'], 'Makanan');
  });

  test('WITA business day reset rules for Mon-Fri 00:00 and Sat-Sun 01:00', () async {
    // Mon 2026-12-21 00:00 WITA = Sun 2026-12-20 16:00 UTC
    final monMidnight = DateTime.utc(2026, 12, 20, 16, 0);
    expect(
      AppDatabase.businessDayStartWita(monMidnight),
      DateTime.utc(2026, 12, 21, 0, 0),
    );

    // Fri 2026-12-25 23:59 WITA = Fri 2026-12-25 15:59 UTC
    final friLate = DateTime.utc(2026, 12, 25, 15, 59);
    expect(
      AppDatabase.businessDayStartWita(friLate),
      DateTime.utc(2026, 12, 25, 0, 0),
    );

    // Sat 2026-12-26 00:30 WITA = Fri 2026-12-25 16:30 UTC (masih ikut hari Jumat sebelum 01:00)
    final satBeforeReset = DateTime.utc(2026, 12, 25, 16, 30);
    expect(
      AppDatabase.businessDayStartWita(satBeforeReset),
      DateTime.utc(2026, 12, 25, 0, 0),
    );

    // Sat 2026-12-26 01:00 WITA = Fri 2026-12-25 17:00 UTC (reset Sabtu!)
    final satAtReset = DateTime.utc(2026, 12, 25, 17, 0);
    expect(
      AppDatabase.businessDayStartWita(satAtReset),
      DateTime.utc(2026, 12, 26, 1, 0),
    );

    // Sun 2026-12-27 00:45 WITA = Sat 2026-12-26 16:45 UTC (masih ikut hari Sabtu sebelum 01:00)
    final sunBeforeReset = DateTime.utc(2026, 12, 26, 16, 45);
    expect(
      AppDatabase.businessDayStartWita(sunBeforeReset),
      DateTime.utc(2026, 12, 26, 1, 0),
    );

    // Sun 2026-12-27 01:00 WITA = Sat 2026-12-26 17:00 UTC (reset Minggu!)
    final sunAtReset = DateTime.utc(2026, 12, 26, 17, 0);
    expect(
      AppDatabase.businessDayStartWita(sunAtReset),
      DateTime.utc(2026, 12, 27, 1, 0),
    );

    // Mon 2026-12-28 00:00 WITA = Sun 2026-12-27 16:00 UTC (reset Senin 00:00!)
    final nextMon = DateTime.utc(2026, 12, 27, 16, 0);
    expect(
      AppDatabase.businessDayStartWita(nextMon),
      DateTime.utc(2026, 12, 28, 0, 0),
    );

    // Verify DB queries respect reset boundary while keeping export history intact
    final database = AppDatabase();
    await database.initialize(inMemory: true);
    addTearDown(database.close);
    await database.addProduct(Product('Americano', 20000, 'Kopi'));
    final p = (await database.products()).single;

    // Sale on Sat 2026-12-26 00:30 WITA (stored as UTC -> 2026-12-25T16:30:00.000Z)
    await database.saveSale(
      transactionNumber: 'TRX-OLD',
      customerName: 'Tamu Jumat Malam',
      paymentMethod: 'Tunai',
      createdAt: satBeforeReset,
      items: [CartItem(p)],
      dailyNumber: 1,
    );

    // Before Sat 01:00 WITA: still visible, next daily number is 2
    expect((await database.recentSales(now: satBeforeReset)).length, 1);
    expect(await database.nextDailyNumber(now: satBeforeReset), 2);
    expect((await database.todaySummary(now: satBeforeReset))['revenue'], 20000);

    // At Sat 01:00 WITA: reset! History empty, next daily number back to 1
    expect(await database.recentSales(now: satAtReset), isEmpty);
    expect(await database.nextDailyNumber(now: satAtReset), 1);
    expect((await database.todaySummary(now: satAtReset))['revenue'], 0);

    // Export still contains the old sale!
    final exported = await database.salesForExport(
      from: DateTime(2026, 12, 25),
      to: DateTime(2026, 12, 26),
    );
    expect(exported.length, 1);
    expect(exported.single['transaction_number'], 'TRX-OLD');
  });

  test('validateBackupFile rejects invalid files cleanly', () async {
    final database = AppDatabase();
    await database.initialize(inMemory: true);
    addTearDown(database.close);

    final tempDir = await Directory.systemTemp.createTemp('kasir_kopi_bak_test_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final invalidFile = File('${tempDir.path}/bukan_db.db');
    await invalidFile.writeAsString('ini bukan file sqlite');
    await expectLater(
      database.validateBackupFile(invalidFile.path),
      throwsA(isA<FormatException>()),
    );

    final missingFile = File('${tempDir.path}/tidak_ada.db');
    await expectLater(
      database.validateBackupFile(missingFile.path),
      throwsA(isA<FileSystemException>()),
    );
  });
}
