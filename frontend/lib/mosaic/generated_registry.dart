
import 'panel.dart';
import 'panels/tga_channels_panel.dart' as tga_channels_panel;
import 'panels/tga_models_panel.dart' as tga_models_panel;

List<MosaicPanel> tgaPanels() => <MosaicPanel>[
      tga_channels_panel.mosaicPanel,
      tga_models_panel.mosaicPanel,
    ];
