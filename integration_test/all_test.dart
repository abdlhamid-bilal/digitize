// One entry point for all cases, so that the app is built only once.
import 'cases/cleanup.dart' as cleanup;
import 'cases/imaging.dart' as imaging;
import 'cases/sorting.dart' as sorting;

void main() {
  imaging.main();
  cleanup.main();
  sorting.main();
}
