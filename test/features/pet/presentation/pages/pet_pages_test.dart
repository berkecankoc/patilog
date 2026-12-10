import 'package:patilog/l10n/generated/app_localizations.dart';
import 'dart:io';
import 'package:patilog/features/all_pets_care/presentation/pages/all_pets_care_page.dart';
import '../../../../helpers/all_pets_care_dependencies.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../../../helpers/multi_step_form_helpers.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:patilog/core/router/app_routes.dart';
import 'package:patilog/core/router/app_router.dart';
import 'package:patilog/core/di/injection.dart';
import 'package:patilog/core/error/failure.dart';
import 'package:patilog/core/result/result.dart';
import 'package:patilog/core/storage/image_storage.dart';
import 'package:patilog/features/pet/domain/repositories/pet_repository.dart';
import 'package:patilog/features/pet/domain/use_cases/update_pet.dart';
import 'package:patilog/core/theme/app_theme.dart';
import 'package:patilog/features/pet/domain/entities/pet.dart';
import 'package:patilog/features/pet/domain/use_cases/create_pet.dart';
import 'package:patilog/features/pet/domain/use_cases/delete_pet.dart';
import 'package:patilog/features/pet/presentation/cubit/pet_cubit.dart';
import 'package:patilog/features/pet/presentation/cubit/pet_state.dart';
import 'package:patilog/features/pet/presentation/pages/pet_form_page.dart';
import 'package:patilog/features/pet/presentation/pages/pet_detail_page.dart';
import 'package:patilog/features/pet/presentation/pages/pet_list_page.dart';
import 'package:patilog/features/pet/presentation/widgets/pet_image.dart';
import 'package:patilog/features/pet/presentation/widgets/pet_photo_cropper.dart';
import 'package:image/image.dart' as img;

class MockRepository extends Mock implements PetRepository {}

class MockImageStorage extends Mock implements ImageStorage {}

class MockCreatePet extends Mock implements CreatePet {}

class MockUpdatePet extends Mock implements UpdatePet {}

class MockDeletePet extends Mock implements DeletePet {}

PetCubit makeCubit(PetState state) => PetCubit(
  MockRepository(),
  MockCreatePet(),
  MockUpdatePet(),
  MockDeletePet(),
)..emit(state);

const pet = Pet(
  id: 'pet-1',
  name: 'Fluffy with a very long name',
  breed: 'A breed with a very long name',
  species: PetSpecies.cat,
  sex: PetSex.female,
  reproductiveStatus: ReproductiveStatus.sterilized,
);

void main() {
  setUpAll(() {
    registerFallbackValue(
      const UpdatePetParams(
        name: 'Fluffy',
        species: PetSpecies.cat,
        sex: PetSex.female,
        reproductiveStatus: ReproductiveStatus.sterilized,
      ),
    );
    registerFallbackValue(
      const CreatePetParams(
        name: 'Fluffy',
        species: PetSpecies.cat,
        sex: PetSex.female,
        reproductiveStatus: ReproductiveStatus.sterilized,
      ),
    );
  });

  Future<void> pumpPage(
    WidgetTester tester,
    Widget page,
    PetCubit cubit, {
    double width = 320,
    double height = 720,
    double scale = 2,
    bool keyboard = false,
    Brightness brightness = Brightness.light,
  }) async {
    final imageStorage = MockImageStorage();
    when(() => imageStorage.resolvePath(any())).thenAnswer(
      (invocation) => invocation.positionalArguments.first as String,
    );
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: brightness == Brightness.light ? AppTheme.light : AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            viewInsets: EdgeInsets.only(bottom: keyboard ? 280 : 0),
          ),
          child: child!,
        ),
        home: RepositoryProvider<ImageStorage>.value(
          value: imageStorage,
          child: BlocProvider<PetCubit>.value(value: cubit, child: page),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final detail in [false, true]) {
    for (final size in [const Size(320, 568), const Size(640, 320)]) {
      testWidgets(
        '${detail ? 'profile' : 'pet list'} error retry stays reachable at $size with large text',
        (tester) async {
          final repository = MockRepository();
          when(
            repository.getPets,
          ).thenAnswer((_) async => const Success([pet]));
          when(
            () => repository.getPetById(pet.id),
          ).thenAnswer((_) async => const Success(pet));
          final cubit = PetCubit(
            repository,
            MockCreatePet(),
            MockUpdatePet(),
            MockDeletePet(),
          )..emit(const PetError(LocalDatabaseFailure('Failed to get pets')));
          addTearDown(cubit.close);
          await pumpPage(
            tester,
            detail ? PetDetailPage(petId: pet.id) : const PetListPage(),
            cubit,
            width: size.width,
            height: size.height,
          );
          expect(tester.takeException(), isNull);
          final retry = find.widgetWithText(ElevatedButton, 'Retry');
          await tester.ensureVisible(retry);
          await tester.tap(retry);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Retry'), findsNothing);
          if (detail) {
            verify(() => repository.getPetById(pet.id)).called(1);
          } else {
            verify(repository.getPets).called(1);
          }
        },
      );
    }
  }

  for (final code in ['photo_access_denied', 'picker_error']) {
    testWidgets(
      'photo picker $code reports failure and preserves input and photo on retry',
      (tester) async {
        var attempts = 0;
        const channel = MethodChannel('plugins.flutter.io/image_picker');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (_) async {
            if (attempts++ == 0) throw PlatformException(code: code);
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        final directory = Directory.systemTemp.createTempSync(
          'pet-picker-test-',
        );
        addTearDown(() => directory.deleteSync(recursive: true));
        final file = File('${directory.path}/photo.png');
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.orange, BlendMode.src);
        final picture = recorder.endRecording();
        final image = (await tester.runAsync(() => picture.toImage(1, 1)))!;
        picture.dispose();
        PaintingBinding.instance.imageCache.putIfAbsent(
          // The form's 120 logical-pixel photo at this harness's pixel ratio 1.
          PetPhotoImage(file, 120),
          () => OneFrameImageStreamCompleter(
            Future.value(ImageInfo(image: image)),
          ),
        );
        addTearDown(PaintingBinding.instance.imageCache.clear);
        final storedPet = pet.copyWith(imagePath: file.path);
        final update = MockUpdatePet();
        when(() => update(storedPet, any())).thenAnswer(
          (_) async => const Error(LocalDatabaseFailure('Could not save pet')),
        );
        final cubit = PetCubit(
          MockRepository(),
          MockCreatePet(),
          update,
          MockDeletePet(),
        );
        addTearDown(cubit.close);
        await pumpPage(tester, PetFormPage(pet: storedPet), cubit, scale: 1);
        await enterFormText(
          tester,
          find.byType(TextFormField, skipOffstage: false).first,
          'Updated Buddy',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Change photo'));
        await tester.tap(find.text('Change photo'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.text(
            code == 'photo_access_denied'
                ? 'Photo access was denied. Allow access in Settings and try again.'
                : 'Could not select a photo. Please try again.',
          ),
          findsOneWidget,
        );
        expect(find.byTooltip('Remove photo'), findsOneWidget);
        expect(find.text('Updated Buddy'), findsOneWidget);
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(attempts, 2);
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byTooltip('Remove photo'), findsOneWidget);
        await submitForm(tester);
        await tester.pumpAndSettle();
        final params =
            verify(() => update(storedPet, captureAny())).captured.single
                as UpdatePetParams;
        expect(params.name, 'Updated Buddy');
        expect(params.sourceImagePath, file.path);
      },
    );
  }

  testWidgets('cancelling photo selection does not show an error', (
    tester,
  ) async {
    const channel = MethodChannel('plugins.flutter.io/image_picker');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final cubit = makeCubit(const PetInitial());
    addTearDown(cubit.close);
    await pumpPage(tester, const PetFormPage(), cubit, scale: 1);
    await tester.tap(find.text('Add photo'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('Add photo'), findsOneWidget);
  });

  group('photo cropping', () {
    const picker = MethodChannel('plugins.flutter.io/image_picker');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    late Directory directory;

    setUp(() {
      directory = Directory.systemTemp.createTempSync('pet-crop-test-');
    });
    tearDown(() => directory.deleteSync(recursive: true));

    void mockChannels(WidgetTester tester, String pickedPath) {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(picker, (_) async => pickedPath);
      messenger.setMockMethodCallHandler(paths, (call) async {
        if (call.method == 'getTemporaryDirectory') return directory.path;
        throw MissingPluginException();
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(picker, null);
        messenger.setMockMethodCallHandler(paths, null);
      });
    }

    /// Decoding, cropping and writing use real isolates and file IO.
    Future<void> waitFor(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 300 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(done(), isTrue);
    }

    bool cropReady(WidgetTester tester) =>
        find.widgetWithText(FilledButton, 'Use photo').evaluate().isNotEmpty &&
        tester
                .widget<FilledButton>(
                  find.widgetWithText(FilledButton, 'Use photo'),
                )
                .onPressed !=
            null;

    Future<UpdatePetParams Function()> pumpEdit(WidgetTester tester) async {
      final editable = pet.copyWith(name: 'Fluffy');
      final update = MockUpdatePet();
      when(() => update(editable, any())).thenAnswer(
        (_) async => const Error(LocalDatabaseFailure('Could not save pet')),
      );
      final cubit = PetCubit(
        MockRepository(),
        MockCreatePet(),
        update,
        MockDeletePet(),
      );
      addTearDown(cubit.close);
      await pumpPage(tester, PetFormPage(pet: editable), cubit, scale: 1);
      return () =>
          verify(() => update(editable, captureAny())).captured.single
              as UpdatePetParams;
    }

    testWidgets(
      'a picked photo joins the draft only after cropping and can be cropped again',
      (tester) async {
        final source = File('${directory.path}/picked.png')
          ..writeAsBytesSync(
            img.encodePng(
              img.Image(width: 300, height: 200)
                ..clear(img.ColorRgb8(200, 120, 40)),
            ),
          );
        mockChannels(tester, source.path);
        final saved = await pumpEdit(tester);

        await revealFormField(
          tester,
          find.text('Add photo', skipOffstage: false),
        );
        await tester.tap(find.text('Add photo'));
        await waitFor(tester, () => cropReady(tester));
        await tester.tap(find.byTooltip('Cancel'));
        await tester.pumpAndSettle();
        expect(find.byType(PetPhotoCropper), findsNothing);
        expect(find.text('Add photo'), findsOneWidget);

        await tester.tap(find.text('Add photo'));
        await waitFor(tester, () => cropReady(tester));
        await tester.tap(find.text('Use photo'));
        await waitFor(
          tester,
          () => find.byTooltip('Crop photo').evaluate().isNotEmpty,
        );
        final crops = directory
            .listSync()
            .whereType<File>()
            .where((file) => file.path.contains('pet_crop_'))
            .toList();
        expect(crops, hasLength(1));

        await tester.tap(find.byTooltip('Crop photo'));
        await waitFor(tester, () => cropReady(tester));
        await tester.tap(find.byTooltip('Cancel'));
        await tester.pumpAndSettle();

        await submitForm(tester);
        await tester.pumpAndSettle();
        final path = saved().sourceImagePath!;
        expect(path, crops.single.path);
        final cropped = img.decodeJpg(File(path).readAsBytesSync())!;
        expect(cropped.width, cropped.height);

        // Closing the form deletes the temporary pick and crop.
        await tester.pumpWidget(const SizedBox());
        await waitFor(
          tester,
          () => !source.existsSync() && !crops.single.existsSync(),
        );
      },
    );

    testWidgets('an undecodable picked photo is added as is with a notice', (
      tester,
    ) async {
      final source = File('${directory.path}/picked.heic')
        ..writeAsBytesSync('not an image'.codeUnits);
      mockChannels(tester, source.path);
      final saved = await pumpEdit(tester);

      await revealFormField(
        tester,
        find.text('Add photo', skipOffstage: false),
      );
      await tester.tap(find.text('Add photo'));
      await waitFor(
        tester,
        () => find
            .text('This photo can\'t be cropped, so it was added as is.')
            .evaluate()
            .isNotEmpty,
      );
      expect(find.byType(PetPhotoCropper), findsNothing);
      // The notice covers the fixed save action until dismissed.
      ScaffoldMessenger.of(tester.element(find.byType(SnackBar)))
          .hideCurrentSnackBar();
      await tester.pumpAndSettle();

      await submitForm(tester);
      await tester.pumpAndSettle();
      expect(saved().sourceImagePath, source.path);
    });
  });

  testWidgets('photo retry callback is safe after leaving the form', (
    tester,
  ) async {
    var attempts = 0;
    const channel = MethodChannel('plugins.flutter.io/image_picker');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      _,
    ) async {
      attempts++;
      throw PlatformException(code: 'photo_access_denied');
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final cubit = makeCubit(const PetInitial());
    addTearDown(cubit.close);
    await pumpPage(tester, const PetFormPage(), cubit, scale: 1);
    await tester.tap(find.text('Add photo'));
    await tester.pumpAndSettle();
    final retry = tester
        .widget<SnackBar>(find.byType(SnackBar))
        .action!
        .onPressed;
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(),
      ),
    );
    retry();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(attempts, 1);
  });

  for (final validPhoto in [false, true]) {
    testWidgets(
      'photo ${validPhoto ? 'shows remove when decoded' : 'shows add without remove on error'}',
      (tester) async {
        final directory = Directory.systemTemp.createTempSync(
          'pet-photo-test-',
        );
        addTearDown(() => directory.deleteSync(recursive: true));
        final file = File('${directory.path}/photo.png');
        if (validPhoto) {
          final recorder = ui.PictureRecorder();
          Canvas(recorder).drawColor(Colors.orange, BlendMode.src);
          final picture = recorder.endRecording();
          final image = (await tester.runAsync(() => picture.toImage(1, 1)))!;
          picture.dispose();
          PaintingBinding.instance.imageCache.putIfAbsent(
            // The form's 120 logical-pixel photo at this harness's pixel ratio 1.
            PetPhotoImage(file, 120),
            () => OneFrameImageStreamCompleter(
              Future.value(ImageInfo(image: image)),
            ),
          );
          addTearDown(PaintingBinding.instance.imageCache.clear);
        }
        final cubit = makeCubit(const PetInitial());
        addTearDown(cubit.close);
        await pumpPage(
          tester,
          PetFormPage(pet: pet.copyWith(imagePath: file.path)),
          cubit,
          scale: 1,
        );
        await editForm(tester);
        if (!validPhoto) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          });
        }
        await tester.pumpAndSettle();
        expect(
          find.text('Add photo'),
          validPhoto ? findsNothing : findsOneWidget,
        );
        expect(
          find.byTooltip('Remove photo'),
          validPhoto ? findsOneWidget : findsNothing,
        );
        if (validPhoto) {
          final photoBounds = tester.getRect(
            find.byWidgetPredicate(
              (widget) => widget is Material && widget.shape is CircleBorder,
            ),
          );
          final removeBounds = tester.getRect(find.byTooltip('Remove photo'));
          expect(removeBounds.top, greaterThanOrEqualTo(photoBounds.bottom));
          final detailsTop = tester.getTopLeft(find.text('Basic details')).dy;
          await tester.tap(find.byTooltip('Remove photo'));
          await tester.pumpAndSettle();
          expect(find.text('Add photo'), findsOneWidget);
          expect(find.byTooltip('Remove photo'), findsNothing);
          expect(tester.getTopLeft(find.text('Basic details')).dy, detailsTop);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final brightness in Brightness.values) {
    for (final (width, scale) in [(320.0, 2.0), (800.0, 1.0)]) {
      testWidgets('dropdown menus align with fields at $width in $brightness', (
        tester,
      ) async {
        final cubit = makeCubit(const PetInitial());
        addTearDown(cubit.close);
        await pumpPage(
          tester,
          const PetFormPage(),
          cubit,
          width: width,
          scale: scale,
          brightness: brightness,
        );
        await enterFormText(
          tester,
          find.widgetWithText(TextFormField, 'Name', skipOffstage: false),
          'Milo',
        );
        for (final field in [
          find.byType(DropdownButtonFormField<PetSpecies>, skipOffstage: false),
          find.byType(DropdownButtonFormField<PetSex>, skipOffstage: false),
          find.byType(
            DropdownButtonFormField<ReproductiveStatus>,
            skipOffstage: false,
          ),
        ]) {
          await revealFormField(tester, field);
          await tester.pumpAndSettle();
          final fieldBounds = tester.getRect(field);
          await tester.tap(field);
          await tester.pumpAndSettle();
          final menu = find.byWidgetPredicate(
            (widget) =>
                widget is ClipRRect &&
                widget.borderRadius == BorderRadius.circular(16),
          );
          expect(menu, findsOneWidget);
          final menuBounds = tester.getRect(menu);
          expect(menuBounds.left, closeTo(fieldBounds.left, 0.1));
          expect(menuBounds.right, closeTo(fieldBounds.right, 0.1));
          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      });
      testWidgets('pet cards fit $width at $scale in $brightness', (
        tester,
      ) async {
        final cubit = makeCubit(const PetsLoaded([pet]));
        addTearDown(cubit.close);
        await pumpPage(
          tester,
          const PetListPage(),
          cubit,
          width: width,
          scale: scale,
          brightness: brightness,
        );
        expect(find.text(pet.name), findsOneWidget);
        expect(tester.takeException(), isNull);
        final semantics = tester.ensureSemantics();
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        semantics.dispose();
      });
      testWidgets('form fits $width at $scale with keyboard in $brightness', (
        tester,
      ) async {
        final cubit = makeCubit(const PetInitial());
        addTearDown(cubit.close);
        await pumpPage(
          tester,
          const PetFormPage(pet: pet),
          cubit,
          width: width,
          scale: scale,
          brightness: brightness,
          keyboard: true,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Save changes').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('save failure keeps input and allows retry', (tester) async {
    final createPet = MockCreatePet();
    final cubit = PetCubit(
      MockRepository(),
      createPet,
      MockUpdatePet(),
      MockDeletePet(),
    );
    addTearDown(cubit.close);
    when(() => createPet(any())).thenAnswer(
      (_) async =>
          const Error(LocalDatabaseFailure('Could not save. Please retry.')),
    );
    await pumpPage(tester, const PetFormPage(), cubit, scale: 1);
    await enterFormText(
      tester,
      find.byType(TextFormField, skipOffstage: false).first,
      'Fluffy',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await submitForm(tester);
    expect(find.text('Failed to create pet'), findsOneWidget);
    expect(find.text('Could not save. Please retry.'), findsNothing);
    expect(find.text('Fluffy'), findsOneWidget);
    expect(
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
      isNotNull,
    );
    verify(() => createPet(any())).called(1);
  });

  for (final exit in ['system', 'app bar']) {
    testWidgets('updated pet name appears in list after $exit', (tester) async {
      var currentPet = pet;
      final repository = MockRepository();
      final update = MockUpdatePet();
      when(
        () => repository.getPets(),
      ).thenAnswer((_) async => Success([currentPet]));
      when(
        () => repository.getPetById(pet.id),
      ).thenAnswer((_) async => Success(currentPet));
      when(() => update(pet, any())).thenAnswer((invocation) async {
        final params = invocation.positionalArguments[1] as UpdatePetParams;
        currentPet = pet.copyWith(name: params.name);
        return const Success<void>(null);
      });
      registerAllPetsCare(repository);
      getIt.registerFactory<PetCubit>(
        () => PetCubit(repository, MockCreatePet(), update, MockDeletePet()),
      );
      addTearDown(() => getIt.unregister<PetCubit>());
      final router = GoRouter(
        initialLocation: AppRoutes.pets,
        routes: appRouter.configuration.routes,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: AppTheme.light,
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(pet.name));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Edit profile'));
      await tester.tap(find.byTooltip('Edit profile'));
      await tester.pumpAndSettle();
      await enterFormText(
        tester,
        find.byType(TextFormField, skipOffstage: false).first,
        'Updated pet name',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await reviewForm(tester);
      expect(find.text('Save changes').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Updated pet name'), findsOneWidget);
      if (exit == 'system') {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byType(BackButton));
      }
      await tester.pumpAndSettle();
      expect(find.byType(AllPetsCarePage), findsOneWidget);
      expect(find.text('Updated pet name'), findsOneWidget);
      expect(find.text(pet.name), findsNothing);
      verify(() => repository.getPets()).called(2);
      expect(router.canPop(), isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('pet card opens the selected profile', (tester) async {
    final cubit = makeCubit(const PetsLoaded([pet]));
    addTearDown(cubit.close);
    final router = GoRouter(
      initialLocation: AppRoutes.pets,
      routes: [
        GoRoute(
          path: AppRoutes.pets,
          builder: (context, state) => BlocProvider<PetCubit>.value(
            value: cubit,
            child: const PetListPage(),
          ),
        ),
        GoRoute(
          path: AppRoutes.petDetail(pet.id),
          builder: (context, state) =>
              const Scaffold(body: Text('Selected profile')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: AppTheme.light,
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(pet.name));
    await tester.pumpAndSettle();
    expect(find.text('Selected profile'), findsOneWidget);
  });
}
