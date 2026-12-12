
import 'store.dart';
import 'pages_repository.dart';

export 'pages_repository.dart';

class PagesService extends PagesRepository {
  PagesService(HarnessStore store) : super(store.root);
}
