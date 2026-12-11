/// A controlled category catalog shared by the rule parser and the classic
/// (major -> sub) entry mode.
///
/// IDs are stable contract values; adding a category is additive. Renaming an
/// id is a breaking change and requires a major version + migration (COMPAT-1).
class Category {
  final String id;
  final String name;
  final String? parentId;
  final List<String> keywords;

  const Category({
    required this.id,
    required this.name,
    required this.keywords,
    this.parentId,
  });

  bool get isMajor => parentId == null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'parent_id': parentId,
        'keywords': keywords,
      };
}

/// Default catalog. `# ASSUMPTION: the default set is release configuration
/// (GOV-3); user-added categories are a later additive feature.`
class CategoryCatalog {
  static const defaults = <Category>[
    Category(
        id: 'food',
        name: '餐饮',
        keywords: [
          '吃饭', '饭', '午餐', '午饭', '晚餐', '晚饭', '早餐', '早饭',
          '外卖', '买菜', '聚餐', '烧烤', '火锅', '奶茶', '吃东西',
        ]),
    Category(
        id: 'coffee',
        name: '咖啡',
        parentId: 'food',
        keywords: ['咖啡', '拿铁', '美式', '瑞幸', '星巴克', '手冲']),
    Category(
        id: 'transport',
        name: '交通',
        keywords: [
          '打车', '地铁', '公交', '滴滴', 'uber', '加油', '停车',
          '高铁', '火车', '机票', '打车钱', '车费',
        ]),
    Category(
        id: 'shopping',
        name: '购物',
        keywords: [
          '买东西', '购物', '淘宝', '京东', '拼多多', '衣服', '买衣服',
          '鞋', '买鞋', '快递', '剁手',
        ]),
    Category(
        id: 'daily',
        name: '日用',
        keywords: ['日用品', '超市', '纸巾', '洗衣液', '牙膏', '家居']),
    Category(
        id: 'housing',
        name: '居住',
        keywords: ['房租', '水电', '物业', '燃气', '电费', '水费', '房贷']),
    Category(
        id: 'entertainment',
        name: '娱乐',
        keywords: ['电影', '游戏', 'KTV', '演唱会', '会员', 'Subscription', '视频会员']),
    Category(
        id: 'health',
        name: '医疗',
        keywords: ['医院', '买药', '看病', '体检', '挂号', '药店']),
    Category(
        id: 'education',
        name: '教育',
        keywords: ['学费', '买书', '课程', '培训', '考试', '网课']),
    Category(
        id: 'telecom',
        name: '通讯',
        keywords: ['话费', '流量', '宽带', '充话费']),
    Category(
        id: 'sports',
        name: '运动',
        keywords: ['健身', '游泳', '打球', '运动', '瑜伽']),
    Category(
        id: 'salary',
        name: '工资',
        keywords: ['工资', '收入', '收到', '进账', '报销', '奖金', '红包']),
  ];

  /// Longest-keyword-first lookup so '晚饭' wins over '饭'.
  static Category? findByKeyword(String text) {
    final sorted = [...defaults]..sort((a, b) {
        final ak = a.keywords.fold<int>(0, (m, k) => k.length > m ? k.length : m);
        final bk = b.keywords.fold<int>(0, (m, k) => k.length > m ? k.length : m);
        return bk.compareTo(ak);
      });
    for (final cat in sorted) {
      for (final key in cat.keywords) {
        if (text.toLowerCase().contains(key.toLowerCase())) return cat;
      }
    }
    return null;
  }

  static List<Category> majors() =>
      defaults.where((c) => c.isMajor).toList(growable: false);

  static List<Category> subsOf(String majorId) =>
      defaults.where((c) => c.parentId == majorId).toList(growable: false);
}
