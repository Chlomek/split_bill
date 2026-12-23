import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:split_bill/features/receipt_scan/data/receipt_ocr_layout.dart';
import 'package:split_bill/features/receipt_scan/data/receipt_text_parser.dart';
import 'package:split_bill/features/receipt_scan/domain/receipt_scan_result.dart';

const _char = 10.0, _height = 20.0, _right = 420.0;

/// Builds OCR output for a printed receipt. In each row, `|` separates
/// columns: the first is left aligned, the last right aligned, and any others
/// sit in between. Every column is its own OCR line, and all the lines of one
/// column come before the next column, as ML Kit returns them.
List<OcrLine> photo(
  List<String> rows, {
  double tilt = 0,
  double jitter = 0,
  double pitch = 30,
}) {
  final random = Random(1);
  final angle = tilt * pi / 180;
  Point<double> turn(double x, double y) => Point(
    x * cos(angle) - y * sin(angle) + 300,
    x * sin(angle) + y * cos(angle) + 300,
  );
  final columns = <int, List<OcrLine>>{};
  for (var r = 0; r < rows.length; r++) {
    final cells = rows[r].split('|');
    for (var c = 0; c < cells.length; c++) {
      final cell = cells[c].trim();
      if (cell.isEmpty) continue;
      var x = c == 0
          ? 0.0
          : c == cells.length - 1
          ? _right - cell.length * _char
          : 200.0 + (c - 1) * 90;
      final y = r * pitch + (random.nextDouble() * 2 - 1) * jitter;
      final words = <OcrWord>[];
      for (final text in cell.split(' ')) {
        final right = x + text.length * _char;
        words.add(
          OcrWord(text, [
            turn(x, y),
            turn(right, y),
            turn(right, y + _height),
            turn(x, y + _height),
          ]),
        );
        x = right + _char;
      }
      columns.putIfAbsent(c, () => []).add(OcrLine(words));
    }
  }
  return [for (final c in columns.keys.toList()..sort()) ...columns[c]!];
}

ReceiptScanResult read(
  List<String> rows, {
  double tilt = 0,
  double jitter = 0,
}) => parseReceiptPages([photo(rows, tilt: tilt, jitter: jitter)]);

/// `name x quantity = line total` for every item.
List<String> items(ReceiptScanResult r) => [
  for (final i in r.items)
    '${i.name} x${i.quantity} = ${(i.price * i.quantity).toStringAsFixed(2)}',
];

void main() {
  const tesco = [
    'TESCO',
    'Vršovická 1527/68b',
    'IČO: 45308314',
    'Rohlík tukový | 19,90B',
    'Mléko polotučné 1,5% | 24,90B',
    'Máslo 250g | 39,80B',
    'Celkem | 84,60',
    'Platební karta | 84,60',
    'DPH B 12% | 9,06',
    '12.12.2026 18:45',
  ];

  group('rows by position', () {
    for (final tilt in [-4.0, 0.0, 4.0, 90.0]) {
      test('names and prices in separate columns, tilt $tilt', () {
        final r = read(tesco, tilt: tilt, jitter: 4);
        expect(items(r), [
          'Rohlík tukový x1 = 19.90',
          'Mléko polotučné 1,5% x1 = 24.90',
          'Máslo 250g x1 = 39.80',
        ]);
        expect(r.totalAmount, 84.60);
        expect(r.merchantName, 'Tesco');
        expect(r.scannerType, ReceiptScannerType.mlKit);
        expect(r.isAiProcessed, false);
      });
    }

    for (final tilt in [-3.0, 3.0]) {
      test('tightly printed rows, tilt $tilt', () {
        final r = parseReceiptPages([
          photo(tesco, tilt: tilt, jitter: 2, pitch: 23),
        ]);
        expect(items(r), [
          'Rohlík tukový x1 = 19.90',
          'Mléko polotučné 1,5% x1 = 24.90',
          'Máslo 250g x1 = 39.80',
        ]);
        expect(r.totalAmount, 84.60);
      });
    }

    test('name and price in one OCR line still work', () {
      expect(items(read(['Kofola 45,00', 'Guláš 159,00'])), [
        'Kofola x1 = 45.00',
        'Guláš x1 = 159.00',
      ]);
    });

    test('a price one row below its name', () {
      expect(
        items(read(['Kofola | 45,00', 'Svíčková na smetaně', '| 189,00'])),
        ['Kofola x1 = 45.00', 'Svíčková na smetaně x1 = 189.00'],
      );
    });

    test('nothing on the photo', () {
      final r = parseReceiptPages([[]]);
      expect(r.items, isEmpty);
      expect(r.totalAmount, isNull);
    });
  });

  group('prices', () {
    for (final (printed, value) in [
      ('19,90 B', '19.90'),
      ('1 234,50', '1234.50'),
      ('1.234,50', '1234.50'),
      ('45,-', '45.00'),
      ('19, 90', '19.90'),
      ('19.90 Kč', '19.90'),
      ('45 Kč', '45.00'),
      ('1O,90', '10.90'),
    ]) {
      test('"$printed"', () {
        expect(items(read(['Něco | $printed', 'Kofola | 45,00'])), [
          'Něco x1 = $value',
          'Kofola x1 = 45.00',
        ]);
      });
    }

    test('whole numbers in the price column', () {
      final r = read([
        'Restaurace U Medvídka',
        'Stůl 5',
        'Pizza Margherita | 190',
        'Pivo 12° 0,5l | 120',
        'Espresso | 55',
        'Celkem | 365',
      ]);
      expect(items(r), [
        'Pizza Margherita x1 = 190.00',
        'Pivo 12° 0,5l x1 = 120.00',
        'Espresso x1 = 55.00',
      ]);
      expect(r.totalAmount, 365);
      expect(r.merchantName, 'Restaurace U Medvídka');
    });

    test('a number in the name is not a price', () {
      expect(items(read(['Vejce 10', '| 59,90', 'Kofola 0,50 l | 45,00'])), [
        'Vejce 10 x1 = 59.90',
        'Kofola 0,50 l x1 = 45.00',
      ]);
    });
  });

  group('quantities', () {
    test('on the same row', () {
      expect(
        items(
          read([
            'Pivo 2 x 45,00 | 90,00',
            'Rohlík 2,90 x 10 | 29,00 B',
            'Kofola 3 ks | 135,00',
            '4x Espresso | 220,00',
            'Čaj | 2 | 40,00 | 80,00',
          ]),
        ),
        [
          'Pivo x2 = 90.00',
          'Rohlík x10 = 29.00',
          'Kofola x3 = 135.00',
          'Espresso x4 = 220.00',
          'Čaj x2 = 80.00',
        ],
      );
    });

    test('on the row below, with and without the line total', () {
      expect(
        items(
          read([
            'Pivo | 90,00',
            '2 x 45,00',
            'Kofola',
            '3 x 40,00 | 120,00',
            'Čaj',
            '2 ks x 35,00',
          ]),
        ),
        ['Pivo x2 = 90.00', 'Kofola x3 = 120.00', 'Čaj x2 = 70.00'],
      );
    });

    test('a quantity row with its own total, or in whole crowns', () {
      expect(
        items(
          read([
            'Pivo | 90,00',
            '3 ks | 120,00',
            'Káva | 80,00',
            'Čaj 2 x 45 | 90',
          ]),
        ),
        [
          'Pivo x1 = 90.00',
          'Položka x3 = 120.00',
          'Káva x1 = 80.00',
          'Čaj x2 = 90.00',
        ],
      );
    });

    test('a size is not a quantity', () {
      expect(
        items(read(['Ubrousky 33 x 33 | 45,00', 'Osuška 70x140', '| 199,00'])),
        ['Ubrousky 33 x 33 x1 = 45.00', 'Osuška 70x140 x1 = 199.00'],
      );
    });

    test('on the row above', () {
      expect(items(read(['2 x 45,00', 'Pivo | 90,00', 'Guláš | 159,00'])), [
        'Pivo x2 = 90.00',
        'Guláš x1 = 159.00',
      ]);
    });

    test('weighed goods are one piece', () {
      expect(
        items(read(['Banány', '0,456 kg x 39,90 | 18,19', 'Sýr | 50,00'])),
        ['Banány x1 = 18.19', 'Sýr x1 = 50.00'],
      );
    });

    test('a quantity column is not part of the price', () {
      final r = read([
        '1 | Guláš | 159,00',
        '2 | Pivo | 145,00',
        '1 | Kofola | 45,00',
        'Celkem | 349,00',
      ]);
      expect(items(r), [
        'Guláš x1 = 159.00',
        'Pivo x2 = 145.00',
        'Kofola x1 = 45.00',
      ]);
    });

    test(
      'a number close to the price is not thousands when the total says so',
      () {
        final r = read(['Pivo 2 145,00', 'Guláš 159,00', 'Celkem | 304,00']);
        expect(r.items.first.price * r.items.first.quantity, 145);
        expect(r.totalAmount, 304);
      },
    );

    test('line numbers are not quantities', () {
      expect(
        items(read(['1 Guláš | 159,00', '2 Pivo | 45,00', '3 Čaj | 40,00'])),
        ['Guláš x1 = 159.00', 'Pivo x1 = 45.00', 'Čaj x1 = 40.00'],
      );
    });
  });

  group('discounts', () {
    test('comes off the item it names, or the one above', () {
      final r = read([
        'Máslo 250g | 59,90',
        'Pivo Plzeň | 100,00',
        'Rohlík | 10,00',
        'Sleva Pivo Plzeň | -20,00',
        'Káva | 150,00',
        'Sleva 10% | 15,00-',
        'Celkem | 284,90',
      ]);
      expect(items(r), [
        'Máslo 250g x1 = 59.90',
        'Pivo Plzeň x1 = 80.00',
        'Rohlík x1 = 10.00',
        'Káva x1 = 135.00',
      ]);
      expect(r.items[1].discount, 20);
      expect(r.generalDiscount, isNull);
      expect(r.totalAmount, 284.90);
    });

    test('is spread over the pieces', () {
      final r = read(['Pivo 2 x 50,00 | 100,00', 'Sleva | -20,00']);
      expect(r.items.single.quantity, 2);
      expect(r.items.single.price, 40);
    });

    test('a coupon on the whole purchase stays separate', () {
      final r = read([
        'Máslo | 60,00',
        'Káva | 140,00',
        'Mezisoučet | 200,00',
        'Kupon 10% | -20,00',
        'K úhradě | 180,00',
      ]);
      expect(items(r), ['Máslo x1 = 60.00', 'Káva x1 = 140.00']);
      expect(r.generalDiscount, 20);
      expect(r.totalAmount, 180);
    });

    test('a free or cancelled item is left out', () {
      final r = read([
        'Rohlík | 19,90',
        'Káva | 140,00',
        'STORNO Rohlík | -19,90',
        'Celkem | 140,00',
      ]);
      expect(items(r), ['Káva x1 = 140.00']);
      expect(r.totalAmount, 140);
    });

    test('a summary of the discounts is not another discount', () {
      for (final summary in [
        'Sleva celkem | 30,00',
        'Celková sleva | -30,00',
      ]) {
        final r = read([
          'Káva | 150,00',
          'Sleva | -30,00',
          'Čaj | 40,00',
          summary,
          'Celkem | 160,00',
        ]);
        expect(items(r), ['Káva x1 = 120.00', 'Čaj x1 = 40.00']);
        expect(r.generalDiscount, isNull);
        expect(r.totalAmount, 160);
      }
    });

    test('a summary counts when it is the only discount printed', () {
      final r = read([
        'Káva | 150,00',
        'Čaj | 40,00',
        'Celková sleva | -30,00',
        'Celkem | 160,00',
      ]);
      expect(items(r), ['Káva x1 = 150.00', 'Čaj x1 = 40.00']);
      expect(r.generalDiscount, 30);
      expect(r.totalAmount, 160);
    });

    test('returned bottles do not make the last item cheaper', () {
      final r = read([
        'Káva | 150,00',
        'Vratné lahve | -30,00',
        'Celkem | 120,00',
      ]);
      expect(items(r), ['Káva x1 = 150.00']);
      expect(r.generalDiscount, 30);
      expect(r.totalAmount, 120);
    });

    test('a coupon still counts when the total was not read', () {
      final r = read(['Máslo | 60,00', 'Káva | 140,00', 'Kupon | -20,00']);
      expect(r.totalAmount, 180);
    });
  });

  group('total', () {
    test('ignores VAT, savings and payment', () {
      final r = read([
        'Máslo | 60,00',
        'Káva | 140,40',
        'Celkem DPH | 21,47',
        'Celkem bez DPH | 178,93',
        'Celková úspora | 30,00',
        'Celkem | 200,40',
        'Zaokrouhlení | -0,40',
        'K úhradě | 200,00',
        'Hotovost | 500,00',
        'Vráceno | 300,00',
      ]);
      expect(items(r), ['Máslo x1 = 60.00', 'Káva x1 = 140.40']);
      expect(r.totalAmount, 200);
    });

    test('including VAT is the total', () {
      final r = read([
        'Máslo | 60,00',
        'Káva | 140,00',
        'Celkem vč. DPH | 200,00',
      ]);
      expect(r.items, hasLength(2));
      expect(r.totalAmount, 200);
    });

    test('amount one row below', () {
      final r = read([
        'Máslo | 60,00',
        'Káva | 40,00',
        'CELKEM',
        '| 100,00 Kč',
      ]);
      expect(r.totalAmount, 100);
      expect(r.items, hasLength(2));
    });

    test('a product called Total is an item', () {
      final r = read([
        'Colgate Total | 59,90',
        'Káva | 40,00',
        'Celkem | 99,90',
      ]);
      expect(r.items, hasLength(2));
      expect(r.totalAmount, 99.90);
    });

    test('a misread total below the items is dropped', () {
      final r = read(['Máslo | 60,00', 'Káva | 140,00', 'Celkem | 20,00']);
      expect(r.items, hasLength(2));
      expect(r.totalAmount, isNull);
    });

    test('a lower total that was also paid is kept', () {
      final r = read([
        'Máslo | 60,00',
        'Káva | 140,00',
        'Celkem | 150,00',
        'Platební karta | 150,00',
      ]);
      expect(r.totalAmount, 150);
    });

    test('a total above the items is kept, so a missed item shows', () {
      final r = read(['Máslo | 60,00', 'Káva | 140,00', 'Celkem | 250,00']);
      expect(r.totalAmount, 250);
    });
  });

  group('several photos', () {
    const top = [
      'LIDL',
      'Máslo | 60,00',
      'Rohlík | 3,00',
      'Rohlík | 3,00',
      'Káva | 140,00',
    ];
    const bottom = [
      'Rohlík | 3,00',
      'Kava | 140,00',
      'Čaj | 40,00',
      'Celkem | 246,00',
    ];
    const all = [
      'Máslo x1 = 60.00',
      'Rohlík x1 = 3.00',
      'Rohlík x1 = 3.00',
      'Káva x1 = 140.00',
      'Čaj x1 = 40.00',
    ];

    test('overlapping rows count once, repeats in one photo stay', () {
      final r = parseReceiptPages([photo(top), photo(bottom, tilt: 2)]);
      expect(items(r), all);
      expect(r.totalAmount, 246);
      expect(r.merchantName, 'Lidl');
    });

    test('taken bottom first', () {
      final r = parseReceiptPages([photo(bottom), photo(top)]);
      expect(r.items, hasLength(5));
      expect(r.totalAmount, 246);
    });

    test('three photos in any order', () {
      const parts = [
        ['Máslo | 60,00', 'Rohlík | 3,00', 'Káva | 140,00', 'Sýr | 55,00'],
        ['Káva | 140,00', 'Sýr | 55,00', 'Čaj | 40,00', 'Pivo | 45,00'],
        ['Čaj | 40,00', 'Pivo | 45,00', 'Šunka | 70,00', 'Celkem | 413,00'],
      ];
      for (final order in [
        [0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0], //
      ]) {
        final r = parseReceiptPages([for (final i in order) photo(parts[i])]);
        expect(r.items.map((i) => i.price), [
          60, 3, 140, 55, 40, 45, 70, //
        ], reason: '$order');
        expect(r.totalAmount, 413);
      }
    });

    test('different quantity rows are not an overlap', () {
      final r = parseReceiptPages([
        photo(['Káva | 140,00', 'Pivo', '2 x 45,00']),
        photo(['3 x 20,00', 'Čaj | 60,00', 'Sýr | 50,00']),
      ]);
      expect(items(r), [
        'Káva x1 = 140.00',
        'Pivo x2 = 90.00',
        'Čaj x3 = 60.00',
        'Sýr x1 = 50.00',
      ]);
    });

    test('without an overlap nothing is lost', () {
      final r = parseReceiptPages([
        photo(['Máslo | 60,00', 'Káva | 140,00']),
        photo(['Čaj | 40,00', 'Celkem | 240,00']),
      ]);
      expect(items(r), [
        'Máslo x1 = 60.00',
        'Káva x1 = 140.00',
        'Čaj x1 = 40.00',
      ]);
    });

    test('a quantity row at the start of the next photo', () {
      final r = parseReceiptPages([
        photo(['Káva | 140,00', 'Pivo | 90,00']),
        photo(['2 x 45,00', 'Čaj | 40,00']),
      ]);
      expect(items(r), [
        'Káva x1 = 140.00',
        'Pivo x2 = 90.00',
        'Čaj x1 = 40.00',
      ]);
    });
  });

  group('whole receipts', () {
    test('supermarket with weighed goods and a loyalty discount', () {
      final r = read(
        [
          'Lidl Česká republika v.o.s.',
          'Nárožní 1359/11, 158 00 Praha 5',
          'DIČ: CZ26178541',
          'Vejce M 10ks | 49,90 B',
          'Rohlík tukový',
          '2,90 x 10 | 29,00 B',
          'Banány volné',
          '1,234 kg x 29,90 CZK/kg | 36,90 B',
          'Coca Cola 2,25L | 42,90 C',
          'Sleva Lidl Plus | -10,00',
          'K platbě | 148,70',
          'Karta | 148,70',
          'DPH % | Netto | DPH | Brutto',
          'B 12% | 98,00 | 11,80 | 109,80',
        ],
        tilt: 3,
        jitter: 4,
      );
      expect(items(r).take(3), [
        'Vejce M 10ks x1 = 49.90',
        'Rohlík tukový x10 = 29.00',
        'Banány volné x1 = 36.90',
      ]);
      expect(r.items, hasLength(4));
      expect(r.totalAmount, 148.70);
      expect(r.merchantName, 'Lidl');
    });

    test('restaurant bill with whole crowns and long names', () {
      final r = read(
        [
          'Restaurace Na Růžku',
          'Stůl: 12 | Obsluha: Jana',
          'Pilsner Urquell | 186',
          'Hovězí vývar | 65',
          'Burger | 518',
          'Smažený sýr, hranolky a tatarka vel. 1 | 229',
          'Celkem | 998',
        ],
        tilt: -2,
        jitter: 4,
      );
      expect(r.items.map((i) => i.price), [186, 65, 518, 229]);
      expect(r.totalAmount, 998);
    });
  });

  test('odd text never fails and never gives a bad price', () {
    const parts = [
      'Pivo', 'x', '2', '45,00', '-', '|', 'ks', '3 ks', '1 234,50', '0', //
      'Celkem', 'Sleva', '-20,00', '45,-', 'kg', '0,456', ',', '.', '€', '%',
      '2 x 45', '| 90', 'Kupon', 'K úhradě', '33 x 33', '12.12.2026', '7',
    ];
    final random = Random(7);
    for (var n = 0; n < 5000; n++) {
      final pages = [
        for (var p = 0; p <= n % 3; p++)
          photo([
            for (var r = 0; r < 8; r++)
              [
                for (var w = 0; w <= random.nextInt(5); w++)
                  parts[random.nextInt(parts.length)],
              ].join(' '),
          ], jitter: 6),
      ];
      final r = parseReceiptPages(pages);
      for (final i in r.items) {
        expect(i.quantity, greaterThanOrEqualTo(1));
        // The next screen refuses to save a line without a price.
        expect(i.price * i.quantity, greaterThanOrEqualTo(0.005));
      }
      expect(r.totalAmount ?? 1, greaterThan(0));
    }
  });

  test('an unclear first line is not used as the shop name', () {
    expect(read(['Dobrý den', 'Kofola | 45,00']).merchantName, isNull);
  });
}
