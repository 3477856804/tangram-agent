
import 'call_store.dart';
import 'store.dart';

export 'call_store.dart';

class CallService extends CallStore {
  CallService(HarnessStore store) : super(store.root);
}
