import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// Screen-reader stops of a page: semantics nodes a swipe would land on.
List<String> screenReaderStops(WidgetTester tester) {
  final out = <String>[];

  void visit(SemanticsNode n) {
    final d = n.getSemanticsData();
    final interactive =
        d.hasAction(SemanticsAction.tap) ||
        d.hasAction(SemanticsAction.increase) ||
        d.hasAction(SemanticsAction.setText);
    final speaks =
        d.label.isNotEmpty || d.value.isNotEmpty || d.hint.isNotEmpty;

    if (!n.isMergedIntoParent &&
        !d.flagsCollection.isHidden &&
        !n.isInvisible &&
        (speaks || interactive)) {
      out.add(d.label);
    }
    n.visitChildren((c) {
      visit(c);

      return true;
    });
  }

  // ignore: deprecated_member_use
  visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);

  return out;
}
