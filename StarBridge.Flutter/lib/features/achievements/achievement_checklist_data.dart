/// 「全部 N 个」类成就各自要哪几项。顺序即显示顺序，按星球分组。
/// 名字沿用游戏地点名（data/location-names/location-name-pack.json）；
/// 游戏没有繁体名，繁体按简体转写。
library;

// Veteran awards count repeated runs, without individual sub-awards to tick.
const contractVeteranTarget = 5;
const contractVeteranIds = {
  'contract-tsg-veteran',
  'contract-hyperion-veteran',
  'contract-orison-veteran',
};

typedef ChecklistName = (String zhCn, String zhTw, String en);

typedef ChecklistGroup = ({
  ChecklistName? title,
  List<(String awardId, ChecklistName name)> items,
});

(String, ChecklistName) _station(String code, ChecklistName name) =>
    ('journey-station-rr-$code', name);

(String, ChecklistName) _gauntlet(int n) =>
    ('contract-gauntlet-$n', ('战斗试炼·$n', '戰鬥試煉·$n', 'Gauntlet · $n'));

final Map<String, List<ChecklistGroup>> achievementChecklists = {
  'journey-pyro-all': [
    (
      title: ('殁氧星', '歿氧星', 'Monox'),
      items: [
        _station('p2-l4', ('死局空间站', '死局空間站', 'Checkmate')),
      ],
    ),
    (
      title: ('盛放星', '盛放星', 'Bloom'),
      items: [
        _station('p3-leo', ('轨道讣闻站', '軌道訃聞站', 'Orbituary')),
        _station('p3-l1', ('星光服务站', '星光服務站', 'Starlight Service Station')),
        _station('p3-l3', ('补丁城', '補丁城', 'Patch City')),
      ],
    ),
    (
      title: ('派罗 V', '派羅 V', 'Pyro V'),
      items: [
        _station('p5-l2', ('煤气灯空间站', '煤氣燈空間站', 'Gaslight')),
        _station('p5-l4', ('路德补给站', '路德補給站', "Rod's Fuel 'N Supplies")),
        _station('p5-l5', ('鼠巢空间站', '鼠巢空間站', "Rat's Nest")),
      ],
    ),
    (
      title: ('端点星', '端點星', 'Terminus'),
      items: [
        _station('p6-leo', ('废墟空间站', '廢墟空間站', 'Ruin Station')),
        _station('p6-l3', ('终局空间站', '終局空間站', 'Endgame')),
        _station('p6-l4', ('达德利父女空间站', '達德利父女空間站', 'Dudley & Daughters')),
        _station('p6-l5', ('恩惠加油站', '恩惠加油站', 'Megumi Refueling')),
      ],
    ),
  ],
  'journey-pyro-majors': [
    (
      title: null,
      items: [
        _station('p2-l4', ('死局空间站', '死局空間站', 'Checkmate')),
        _station('p3-leo', ('轨道讣闻站', '軌道訃聞站', 'Orbituary')),
        _station('p6-leo', ('废墟空间站', '廢墟空間站', 'Ruin Station')),
      ],
    ),
  ],
  'journey-stanton': const [
    (
      title: null,
      items: [
        ('journey-lorville', ('罗威尔', '羅威爾', 'Lorville')),
        ('journey-area18', ('18区', '18區', 'Area18')),
        ('journey-orison', ('奥里森', '奧里森', 'Orison')),
        ('journey-new-babbage', ('新巴贝奇', '新巴貝奇', 'New Babbage')),
      ],
    ),
  ],
  'contract-gauntlet-graduate': [
    (title: null, items: [for (var n = 1; n <= 8; n++) _gauntlet(n)]),
  ],
};
