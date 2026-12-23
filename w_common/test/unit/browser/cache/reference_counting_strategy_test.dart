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

      test('should keep references held by a failed getAsync until released',
          () async {
        final completer = Completer<Object>();
        final gets = [
          cache.getAsync(notCachedId, () => completer.future),
          cache.getAsync(notCachedId, () => completer.future),
        ];

        final expectations =
            gets.map((get) => expectLater(get, throwsA(same(error))));
        completer.completeError(error);
        await Future.wait(expectations);
        expect(referenceCountingStrategy.referenceCount(notCachedId), 2);

        await cache.release(notCachedId);
        await cache.release(notCachedId);
        expect(referenceCountingStrategy.referenceCount(notCachedId), 0);
      });

      test('should keep the reference held by a failed get', () async {
        await expectLater(
            cache.get(notCachedId, () => throw error), throwsA(same(error)));

        expect(referenceCountingStrategy.referenceCount(notCachedId), 1);
      });

      test(
          'should not remove a retried value when a failed get is released '
          'after the retry', () async {
        final retriedValue = Object();
        final removedValues = <Object?>[];
        cache.didRemove.listen((context) => removedValues.add(context.value));

        // Consumers A and B both get the value and the factory fails.
        final completer = Completer<Object>();
        final getA = cache.getAsync(notCachedId, () => completer.future);
        final getB = cache.getAsync(notCachedId, () => completer.future);
        final expectations = [
          expectLater(getA, throwsA(same(error))),
          expectLater(getB, throwsA(same(error))),
        ];
        completer.completeError(error);
        await Future.wait(expectations);

        // B retries before A releases its failed get.
        expect(await cache.getAsync(notCachedId, () async => retriedValue),
            same(retriedValue));
        expect(referenceCountingStrategy.referenceCount(notCachedId), 3);

        await cache.release(notCachedId); // A's failed get
        await cache.release(notCachedId); // B's failed get
        await pumpEventQueue();
        expect(referenceCountingStrategy.referenceCount(notCachedId), 1);
        expect(removedValues, isEmpty);

        await cache.release(notCachedId); // B's retried get
        await pumpEventQueue();
        expect(referenceCountingStrategy.referenceCount(notCachedId), isNull);
        expect(removedValues, [same(retriedValue)]);
      });

      test('should call valueFactory again after the failed get is released',
          () async {
        await expectLater(cache.getAsync(notCachedId, () async => throw error),
            throwsA(same(error)));
        await cache.release(notCachedId);
        expect(referenceCountingStrategy.referenceCount(notCachedId), 0);

        final value = Object();
        expect(
            await cache.getAsync(notCachedId, () async => value), same(value));
        expect(referenceCountingStrategy.referenceCount(notCachedId), 1);
      });

      test('should reset the reference count when the failed entry is removed',
          () async {
        await expectLater(cache.getAsync(notCachedId, () async => throw error),
            throwsA(same(error)));
        expect(referenceCountingStrategy.referenceCount(notCachedId), 1);

        await cache.remove(notCachedId);
        expect(referenceCountingStrategy.referenceCount(notCachedId), isNull);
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
