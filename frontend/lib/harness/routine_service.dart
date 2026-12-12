
import 'routine_store.dart';
import 'store.dart';

export 'routine_store.dart';
export 'routine_schedule.dart';

class RoutineService extends RoutineStore {
  RoutineService(HarnessStore store) : super(store.root);
}
