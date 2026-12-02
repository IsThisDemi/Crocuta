import 'dart:math' as math;

/// Shuffles what is still to play, like Apple Music: the queue really
/// changes order, so "Playing Next" shows the order the tracks will play
/// in, and each one plays only once.
///
/// Radio tracks ([isRadio]) stay at the end, in their order: the radio
/// continues a collection, it does not mix into it.
List<T> shuffleUpcoming<T>(
  List<T> upcoming, {
  required bool Function(T) isRadio,
  math.Random? random,
}) {
  final own = [
    for (final t in upcoming)
      if (!isRadio(t)) t,
  ]..shuffle(random);
  return [
    ...own,
    for (final t in upcoming)
      if (isRadio(t)) t,
  ];
}

/// Puts what is still to play back in the collection order, when shuffle is
/// turned off. [originalIndex] says where each track was (null if it was
/// not there: added later, or from the radio), and those stay at the end
/// in the order they are in.
List<T> unshuffleUpcoming<T>(
  List<T> upcoming, {
  required int? Function(T) originalIndex,
}) {
  final known = [
    for (final t in upcoming)
      if (originalIndex(t) != null) t,
  ]..sort((a, b) => originalIndex(a)!.compareTo(originalIndex(b)!));
  return [
    ...known,
    for (final t in upcoming)
      if (originalIndex(t) == null) t,
  ];
}
