import 'dart:async';

import 'package:aegivue/core/api/api_client.dart';
import 'package:aegivue/features/events/data/event_page.dart';
import 'package:aegivue/features/events/data/event_repository.dart';
import 'package:aegivue/features/events/domain/event.dart';
import 'package:aegivue/features/events/presentation/view_models/event_list_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('loads motion events and exposes pagination state', () async {
    final repository = _FakeEventRepository()
      ..pages[1] = Future.value(_page(1, [_event('event-1')], totalPages: 2));
    final viewModel = EventListViewModel(repository);

    await viewModel.load();

    expect(viewModel.items.single.id, 'event-1');
    expect(viewModel.loaded, isTrue);
    expect(viewModel.hasMore, isTrue);
    expect(viewModel.error, isNull);
  });

  test('exposes a failed initial motion event load', () async {
    final failure = StateError('offline');
    final repository = _FakeEventRepository()..pages[1] = Future.error(failure);
    final viewModel = EventListViewModel(repository);

    await viewModel.load();

    expect(viewModel.loaded, isFalse);
    expect(viewModel.error, same(failure));
  });

  test('refresh replaces events and clears a previous error', () async {
    final repository = _FakeEventRepository()
      ..pages[1] = Future.error(StateError('offline'));
    final viewModel = EventListViewModel(repository);
    await viewModel.load();
    repository.pages[1] = Future.value(_page(1, [_event('event-2')]));

    await viewModel.refresh();

    expect(viewModel.items.single.id, 'event-2');
    expect(viewModel.loaded, isTrue);
    expect(viewModel.error, isNull);
  });

  test('an older load cannot overwrite a newer refresh', () async {
    final first = Completer<EventPage>();
    final repository = _FakeEventRepository()..pages[1] = first.future;
    final viewModel = EventListViewModel(repository);

    final initialLoad = viewModel.load();
    repository.pages[1] = Future.value(_page(1, [_event('new')]));
    await viewModel.refresh();
    first.complete(_page(1, [_event('old')]));
    await initialLoad;

    expect(viewModel.items.single.id, 'new');
  });

  test('a pending load completes safely after disposal', () async {
    final pending = Completer<EventPage>();
    final repository = _FakeEventRepository()..pages[1] = pending.future;
    final viewModel = EventListViewModel(repository);

    final loading = viewModel.load();
    viewModel.dispose();
    pending.complete(_page(1, [_event('event-1')]));

    await expectLater(loading, completes);
  });

  test('refresh invalidates an in-flight pagination response', () async {
    final nextPage = Completer<EventPage>();
    final repository = _FakeEventRepository()
      ..pages[1] = Future.value(_page(1, [_event('old-first')], totalPages: 2))
      ..pages[2] = nextPage.future;
    final viewModel = EventListViewModel(repository);
    await viewModel.load();

    final pagination = viewModel.loadMore();
    repository.pages[1] = Future.value(_page(1, [_event('new-first')]));
    await viewModel.refresh();
    nextPage.complete(_page(2, [_event('old-second')], totalPages: 2));
    await pagination;

    expect(viewModel.items.map((item) => item.id), ['new-first']);
  });

  test('loadMore appends unique events from the next page', () async {
    final repository = _FakeEventRepository()
      ..pages[1] = Future.value(
        _page(1, [_event('one'), _event('two')], totalPages: 2),
      )
      ..pages[2] = Future.value(
        _page(2, [_event('two'), _event('three')], totalPages: 2),
      );
    final viewModel = EventListViewModel(repository);
    await viewModel.load();

    await viewModel.loadMore();

    expect(viewModel.items.map((item) => item.id), ['one', 'two', 'three']);
    expect(viewModel.hasMore, isFalse);
  });

  test('successful pagination retry clears the previous error', () async {
    final failure = StateError('offline');
    final repository = _FakeEventRepository()
      ..pages[1] = Future.value(_page(1, [_event('one')], totalPages: 2))
      ..pages[2] = Future.error(failure);
    final viewModel = EventListViewModel(repository);
    await viewModel.load();
    await viewModel.loadMore();
    expect(viewModel.error, same(failure));
    repository.pages[2] = Future.value(
      _page(2, [_event('two')], totalPages: 2),
    );

    await viewModel.loadMore();

    expect(viewModel.error, isNull);
    expect(viewModel.items.map((item) => item.id), ['one', 'two']);
  });

  test(
    'applyCameraFilter updates cameraId, resets to page one, and passes cameraId',
    () async {
      final repository = _FakeEventRepository()
        ..pages[1] = Future.value(_page(1, [_event('one')], totalPages: 2))
        ..pages[2] = Future.value(_page(2, [_event('two')], totalPages: 2));
      final viewModel = EventListViewModel(repository);
      await viewModel.load();
      await viewModel.loadMore();

      repository.pages[1] = Future.value(
        _page(1, [_event('garage-1', cameraId: 'garage')]),
      );
      await viewModel.applyCameraFilter('garage');

      expect(viewModel.cameraId, 'garage');
      expect(viewModel.items.map((item) => item.id), ['garage-1']);
      expect(repository.requests.last, (
        page: 1,
        kind: 'motion',
        cameraId: 'garage',
      ));
    },
  );

  test('applyCameraFilter treats an empty string as null', () async {
    final repository = _FakeEventRepository()
      ..pages[1] = Future.value(_page(1, [_event('one')]));
    final viewModel = EventListViewModel(repository);
    await viewModel.applyCameraFilter('front-door');

    await viewModel.applyCameraFilter('');

    expect(viewModel.cameraId, isNull);
    expect(repository.requests.last, (page: 1, kind: 'motion', cameraId: null));
  });

  test('clearCameraFilter resets cameraId and reloads unfiltered', () async {
    final repository = _FakeEventRepository()
      ..pages[1] = Future.value(_page(1, [_event('one')]));
    final viewModel = EventListViewModel(repository);
    await viewModel.applyCameraFilter('front-door');

    await viewModel.clearCameraFilter();

    expect(viewModel.cameraId, isNull);
    expect(repository.requests.last, (page: 1, kind: 'motion', cameraId: null));
  });

  test('loadMore and refresh preserve the active cameraId filter', () async {
    final repository = _FakeEventRepository()
      ..pages[1] = Future.value(
        _page(1, [_event('one', cameraId: 'garage')], totalPages: 2),
      )
      ..pages[2] = Future.value(
        _page(2, [_event('two', cameraId: 'garage')], totalPages: 2),
      );
    final viewModel = EventListViewModel(repository);
    await viewModel.applyCameraFilter('garage');

    await viewModel.loadMore();
    await viewModel.refresh();

    expect(repository.requests, [
      (page: 1, kind: 'motion', cameraId: 'garage'),
      (page: 2, kind: 'motion', cameraId: 'garage'),
      (page: 1, kind: 'motion', cameraId: 'garage'),
    ]);
  });

  test('an older filtered response cannot overwrite a newer filter', () async {
    final firstFilter = Completer<EventPage>();
    final repository = _FakeEventRepository()..pages[1] = firstFilter.future;
    final viewModel = EventListViewModel(repository);

    final older = viewModel.applyCameraFilter('front-door');
    repository.pages[1] = Future.value(
      _page(1, [_event('garage-event', cameraId: 'garage')]),
    );
    await viewModel.applyCameraFilter('garage');
    firstFilter.complete(
      _page(1, [_event('front-event', cameraId: 'front-door')]),
    );
    await older;

    expect(viewModel.cameraId, 'garage');
    expect(viewModel.items.map((item) => item.id), ['garage-event']);
  });

  test(
    'applyCameraFilter invalidates an in-flight pagination response',
    () async {
      final nextPage = Completer<EventPage>();
      final repository = _FakeEventRepository()
        ..pages[1] = Future.value(_page(1, [_event('old-1')], totalPages: 2))
        ..pages[2] = nextPage.future;
      final viewModel = EventListViewModel(repository);
      await viewModel.load();

      final pagination = viewModel.loadMore();
      repository.pages[1] = Future.value(
        _page(1, [_event('filtered-1', cameraId: 'garage')]),
      );
      await viewModel.applyCameraFilter('garage');
      nextPage.complete(_page(2, [_event('old-2')], totalPages: 2));
      await pagination;

      expect(viewModel.cameraId, 'garage');
      expect(viewModel.items.map((item) => item.id), ['filtered-1']);
    },
  );
}

class _FakeEventRepository extends EventRepository {
  _FakeEventRepository() : super(ApiClient());

  final Map<int, Future<EventPage>> pages = {};
  final List<({int page, String? kind, String? cameraId})> requests = [];

  @override
  Future<EventPage> listPage({
    int page = 1,
    int pageSize = 25,
    String? kind,
    String? cameraId,
  }) {
    requests.add((page: page, kind: kind, cameraId: cameraId));
    return pages[page]!;
  }
}

EventPage _page(int page, List<AegivueEvent> items, {int totalPages = 1}) =>
    EventPage(
      items: items,
      page: page,
      pageSize: 25,
      totalItems: items.length,
      totalPages: totalPages,
    );

AegivueEvent _event(String id, {String cameraId = 'front-door'}) =>
    AegivueEvent(
      id: id,
      cameraId: cameraId,
      cameraName: 'Front Door',
      kind: 'motion',
      startedAt: DateTime.utc(2026, 9, 28),
      endedAt: null,
      score: 0.8,
      metadata: const {},
    );
