import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:patilog/features/pet/presentation/widgets/pet_photo_cropper.dart';
import 'package:patilog/l10n/generated/app_localizations.dart';

Uint8List photo(int width, int height) => img.encodePng(
  img.Image(width: width, height: height)..clear(img.ColorRgb8(200, 120, 40)),
);

/// Cropping decodes and encodes in a background isolate.
Future<void> waitFor(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(done(), isTrue);
}

void main() {
  test('only decodable formats can be cropped', () {
    expect(canCropPetPhoto(photo(4, 3)), isTrue);
    expect(
      canCropPetPhoto(img.encodeJpg(img.Image(width: 4, height: 3))),
      isTrue,
    );
    // HEIC files start with an ISO-BMFF `ftyp` box the decoder cannot read.
    final heic = Uint8List.fromList([
      0,
      0,
      0,
      24,
      ...'ftypheic'.codeUnits,
      0,
      0,
      0,
      0,
      ...'mif1heic'.codeUnits,
    ]);
    expect(canCropPetPhoto(heic), isFalse);
    expect(
      canCropPetPhoto(Uint8List.fromList('not an image'.codeUnits)),
      isFalse,
    );
  });

  Future<Uint8List? Function()> open(
    WidgetTester tester,
    Uint8List image,
  ) async {
    Uint8List? result;
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showPetPhotoCropper(context, image);
              closed = true;
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    // The loading indicator animates until the photo is decoded.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    addTearDown(() => expect(closed, isTrue));
    return () => result;
  }

  bool ready(WidgetTester tester) =>
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Use photo'))
          .onPressed !=
      null;

  testWidgets(
    'a large photo is cropped to a downscaled square JPEG inside the guide',
    (tester) async {
      final result = await open(tester, photo(2400, 1600));
      expect(find.text('Crop photo'), findsOneWidget);
      expect(
        find.text('Drag and pinch to fit your pet in the circle.'),
        findsOneWidget,
      );
      expect(ready(tester), isFalse);
      await waitFor(tester, () => ready(tester));

      await tester.tap(find.text('Use photo'));
      await waitFor(tester, () => result() != null);
      await tester.pumpAndSettle();

      expect(find.byType(PetPhotoCropper), findsNothing);
      expect(img.findFormatForData(result()!), img.ImageFormat.jpg);
      final cropped = img.decodeJpg(result()!)!;
      expect(cropped.width, cropped.height);
      expect(cropped.width, petPhotoMaxSide);
    },
  );

  testWidgets('a small photo keeps its resolution', (tester) async {
    final result = await open(tester, photo(300, 200));
    await waitFor(tester, () => ready(tester));
    await tester.tap(find.text('Use photo'));
    await waitFor(tester, () => result() != null);
    await tester.pumpAndSettle();
    final cropped = img.decodeJpg(result()!)!;
    expect(cropped.width, cropped.height);
    expect(cropped.width, lessThanOrEqualTo(200));
  });

  testWidgets('closing returns no photo', (tester) async {
    final result = await open(tester, photo(300, 200));
    await waitFor(tester, () => ready(tester));
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(PetPhotoCropper), findsNothing);
    expect(result(), isNull);
  });
}
