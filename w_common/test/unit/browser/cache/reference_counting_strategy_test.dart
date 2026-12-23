// Copyright 2016-2018 Workiva Inc.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
// http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
@TestOn('browser')

import 'dart:async';

import 'package:test/test.dart';
import 'package:w_common/src/common/cache/cache.dart';
import 'package:w_common/src/common/cache/reference_counting_strategy.dart';

void main() {
  group('ReferenceCountingStrategy', () {
    late Cache<String, Object?> cache;
    late ReferenceCountingStrategy<String, Object> referenceCountingStrategy;
    const String cachedId = '1';
    final Object cachedValue = Object();
    const String notCachedId = '2';

    setUp(() async {
      referenceCountingStrategy = ReferenceCountingStrategy();
      cache = Cache(referenceCountingStrategy);
      await cache.get(cachedId, () => cachedValue);
    });

    group('onGet', () {
      test('should increment reference count', () async {
        expect(referenceCountingStrategy.referenceCount(cachedId), 1);
        await cache.get(cachedId, () => null);
        expect(referenceCountingStrategy.referenceCount(cachedId), 2);
      });
    });

    group('onRemove', () {
      test('should reset reference count to 0', () async {
        expect(referenceCountingStrategy.referenceCount(cachedId), 1);
        await cache.remove(cachedId);
        expect(referenceCountingStrategy.referenceCount(cachedId), isNull);
      });

      test(
          'should not reset the reference count of a value installed while '
          'the removal is pending', () async {
        final completer = Completer<Object>();
        final firstGet = cache.getAsync(notCachedId, () => completer.future);
        final remove = cache.remove(notCachedId);
        final secondGet = cache.getAsync(notCachedId, () async => Object());
        expect(referenceCountingStrategy.referenceCount(notCachedId), 1);

        completer.complete(Object());
        await Future.wait([firstGet, remove, secondGet]);

        expect(referenceCountingStrategy.referenceCount(notCachedId), 1);
      });
    });

    group('when a get fails', () {
      final error = StateError('Factory Error');

      test('should discard references held by a failed getAsync', () async {
        final completer = Completer<Object>();
        final gets = [
          cache.getAsync(notCachedId, () => completer.future),
          cache.getAsync(notCachedId, () => completer.future),
        ];
        expect(referenceCountingStrategy.referenceCount(notCachedId), 2);

        final expectations =
            gets.map((get) => expectLater(get, throwsA(same(error))));
        completer.completeError(error);
        await Future.wait(expectations);

        expect(referenceCountingStrategy.referenceCount(notCachedId), isNull);
      });

      test('should discard references held by a failed get', () async {
        await expectLater(
            cache.get(notCachedId, () => throw error), throwsA(same(error)));

        expect(referenceCountingStrategy.referenceCount(notCachedId), isNull);
      });

      test(
          'should count references to a retried value from zero and remove '
          'it when its last reference is released', () async {
        final retriedValue = Object();
        cache.didRemove
            .listen(expectAsync1((CacheContext<dynamic, dynamic> context) {
          expect(context.id, notCachedId);
          expect(context.value, same(retriedValue));
        }));

        await expectLater(cache.getAsync(notCachedId, () async => throw error),
            throwsA(same(error)));
        await cache.getAsync(notCachedId, () async => retriedValue);
        expect(referenceCountingStrategy.referenceCount(notCachedId), 1);

        await cache.release(notCachedId);
        expect(referenceCountingStrategy.referenceCount(notCachedId), isNull);
      });

      test('should ignore a release of the failed identifier', () async {
        await expectLater(cache.getAsync(notCachedId, () async => throw error),
            throwsA(same(error)));

        await cache.release(notCachedId);
        expect(referenceCountingStrategy.referenceCount(notCachedId), isNull);

        await cache.getAsync(notCachedId, () async => Object());
        expect(referenceCountingStrategy.referenceCount(notCachedId), 1);
      });
    });

    group('referenceCount', () {
      test('should return number of get calls', () async {
        expect(referenceCountingStrategy.referenceCount(cachedId), 1);
        await cache.get(cachedId, () => cachedValue);
        expect(referenceCountingStrategy.referenceCount(cachedId), 2);
      });

      test('should return null for uncached results', () {
        expect(referenceCountingStrategy.referenceCount(notCachedId), null);
      });
    });

    group('release', () {
      test('should not decrement referenceCount below zero', () async {
        expect(referenceCountingStrategy.referenceCount(notCachedId), isNull);
        await cache.release(notCachedId);
        expect(referenceCountingStrategy.referenceCount(notCachedId), isNull);
      });

      test(
          'should not remove identifier form cache when reference '
          'count is greater than 1', () async {
        cache.didUpdate.listen(
            expectAsync1((CacheContext<dynamic, dynamic> _) {}, count: 0));
        await cache.get(cachedId, () => cachedValue);
        expect(referenceCountingStrategy.referenceCount(cachedId), 2);
        await cache.release(cachedId);
      });

      test(
          'should remove identifier from cache when last reference '
          'is released', () async {
        cache.didUpdate
            .listen(expectAsync1((CacheContext<dynamic, dynamic> context) {
          expect(context.id, cachedId);
          expect(context.value, null);
        }));
        await cache.release(cachedId);
      });

      test(
          'should remove identifier from cache when last reference '
          'is released', () async {
        cache.didUpdate
            .listen(expectAsync1((CacheContext<dynamic, dynamic> context) {
          expect(context.id, cachedId);
          expect(context.value, null);
        }));
        await cache.get(cachedId, () => cachedValue);
        expect(referenceCountingStrategy.referenceCount(cachedId), 2);
        await cache.release(cachedId);
        expect(referenceCountingStrategy.referenceCount(cachedId), 1);
        await cache.release(cachedId);
        expect(referenceCountingStrategy.referenceCount(cachedId), isNull);
      });

      test('should throw StateError when disposed', () async {
        await cache.dispose();
        expect(() => cache.release(cachedId), throwsStateError);
      });
    });
  });
}
