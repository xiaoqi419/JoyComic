/// PicACG MacCMS v10 JSON client with 3-domain failover and category caching.
library;

import 'dart:convert';

import 'package:dio/dio.dart';

import '../../comic_source/domain_discovery.dart';
import '../../foundation/log.dart';
import '../doh_resolver.dart';
import '../domain_health.dart';
import '../json_value.dart';
import '../res.dart';
import '../video/video_source_models.dart';
import 'maccms_video_models.dart';

typedef MacCmsDioFactory = Dio Function(BaseOptions options);

const List<String> picacgMacCmsBaseUrls = <String>[
  'https://macapi1.com/maccms/json/baofeng/',
  'https://macapi2.com/maccms/json/baofeng/',
  'https://macapi3.top/maccms/json/baofeng/',
];

class MacCmsVideoNetwork {
  MacCmsVideoNetwork._create({
    List<String>? baseUrls,
    MacCmsDioFactory? dioFactory,
    HostHealthTracker? endpointHealth,
    DomainDnsResolver? dnsResolver,
  }) : _baseUrls = List<String>.unmodifiable(baseUrls ?? picacgMacCmsBaseUrls),
       _dioFactory = dioFactory ?? Dio.new,
       _usesDefaultDio = dioFactory == null,
       _endpointHealth =
           endpointHealth ??
           (dioFactory == null
               ? SourceDomainRegistry.instance.apiHealth('picacg_video')
               : HostHealthTracker()),
       _dnsResolver = dnsResolver ?? DomainDnsResolver.instance;

  static MacCmsVideoNetwork? _cache;

  factory MacCmsVideoNetwork({
    List<String>? baseUrls,
    MacCmsDioFactory? dioFactory,
    HostHealthTracker? endpointHealth,
    DomainDnsResolver? dnsResolver,
  }) {
    if (baseUrls == null &&
        dioFactory == null &&
        endpointHealth == null &&
        dnsResolver == null) {
      return _cache ??= MacCmsVideoNetwork._create();
    }
    return MacCmsVideoNetwork._create(
      baseUrls: baseUrls,
      dioFactory: dioFactory,
      endpointHealth: endpointHealth,
      dnsResolver: dnsResolver,
    );
  }

  final List<String> _baseUrls;
  final MacCmsDioFactory _dioFactory;
  final bool _usesDefaultDio;
  final HostHealthTracker _endpointHealth;
  final DomainDnsResolver _dnsResolver;

  Dio? _sharedDio;
  List<VideoCategory> _cachedCategories = const <VideoCategory>[];

  List<VideoCategory> get cachedCategories => _cachedCategories;
  HostHealthTracker get endpointHealth => _endpointHealth;

  Dio _acquireDio() {
    if (!_usesDefaultDio) {
      final dio = _dioFactory(_defaultBaseOptions());
      attachResilientDns(dio, resolver: _dnsResolver);
      return dio;
    }
    final existing = _sharedDio;
    if (existing != null) return existing;
    final shared = _dioFactory(_defaultBaseOptions());
    attachResilientDns(shared, resolver: _dnsResolver);
    _sharedDio = shared;
    return shared;
  }

  static BaseOptions _defaultBaseOptions() => BaseOptions(
    connectTimeout: const Duration(seconds: 6),
    receiveTimeout: const Duration(seconds: 12),
    sendTimeout: const Duration(seconds: 8),
    receiveDataWhenStatusError: true,
    responseType: ResponseType.plain,
    headers: const <String, String>{
      'accept': 'application/json, text/plain, */*',
      'user-agent': 'Mozilla/5.0',
    },
  );

  Future<Res<Map<String, dynamic>>> _getJson(
    Map<String, String> queryParameters,
  ) async {
    final candidates = _baseUrls.isNotEmpty ? _baseUrls : picacgMacCmsBaseUrls;
    return runWithEndpointFailover<Res<Map<String, dynamic>>>(
      health: _endpointHealth,
      candidates: candidates,
      dnsResolver: _dnsResolver,
      onFailure: (candidate, failure) {
        Log.w(
          'MacCMS request failed',
          error: '$candidate -> ${failure.name}',
        );
      },
      onAllFailed: () => const Res(null, errorMessage: '哔咔动漫节点连接失败，请稍后重试'),
      attempt: (candidate) async {
        final baseUri = Uri.parse(candidate);
        final uri = baseUri.replace(
          queryParameters: <String, String>{
            ...baseUri.queryParameters,
            ...queryParameters,
          },
        );
        final dio = _acquireDio();
        try {
          final response = await dio.request<String>(
            uri.toString(),
            options: Options(
              method: 'GET',
              validateStatus: (status) => status != null && status < 500,
            ),
          );
          final statusCode = response.statusCode ?? 0;
          if (statusCode >= 500) {
            return FailoverAttempt.transportFailure(
              EndpointFailureClass.serverError,
              fallbackValue: Res(null, errorMessage: '服务器错误 ($statusCode)'),
            );
          }
          final body = response.data;
          if (body == null || body.trim().isEmpty) {
            return FailoverAttempt.transportFailure(
              EndpointFailureClass.empty,
              fallbackValue: const Res(null, errorMessage: '哔咔动漫返回空响应'),
            );
          }
          final decoded = jsonDecode(body);
          if (decoded is! Map) {
            return FailoverAttempt.transportFailure(
              EndpointFailureClass.transform,
              fallbackValue: const Res(null, errorMessage: '哔咔动漫响应格式错误'),
            );
          }
          final map = jsonMap(decoded);
          if (statusCode != 200) {
            final msg = jsonString(map['msg'], fallback: '请求失败 ($statusCode)');
            return FailoverAttempt.businessError(Res(null, errorMessage: msg));
          }
          return FailoverAttempt.success(Res(map));
        } on DioException catch (error) {
          final failureClass =
              error.type == DioExceptionType.connectionTimeout ||
                      error.type == DioExceptionType.receiveTimeout ||
                      error.type == DioExceptionType.sendTimeout
                  ? EndpointFailureClass.timeout
                  : EndpointFailureClass.network;
          return FailoverAttempt.transportFailure(
            failureClass,
            fallbackValue: Res(
              null,
              errorMessage: error.message ?? '网络请求失败',
            ),
          );
        } on FormatException {
          return FailoverAttempt.transportFailure(
            EndpointFailureClass.transform,
            fallbackValue: const Res(null, errorMessage: '哔咔动漫响应解析失败'),
          );
        }
      },
    );
  }

  /// Fetches paginated MacCMS videos (`ac=list`) together with 48 `class` categories.
  Future<
    Res<
      ({
        List<UnifiedVideoItem> items,
        int total,
        List<VideoCategory> categories,
      })
    >
  >
  getVideos({
    int page = 1,
    String typeId = '',
    String searchQuery = '',
  }) async {
    final normalizedPage = page < 1 ? 1 : page;
    final cleanType = typeId.trim();
    final cleanQuery = searchQuery.trim();
    final query = <String, String>{
      'ac': 'list',
      'pg': '$normalizedPage',
      if (cleanType.isNotEmpty && cleanType != '0') 't': cleanType,
      if (cleanQuery.isNotEmpty) 'wd': cleanQuery,
    };

    final res = await _getJson(query);
    if (res.error) return Res(null, errorMessage: res.errorMessage);
    final payload = res.data;

    final rawCategories = payload['class'];
    if (rawCategories is List) {
      final parsedCategories = <VideoCategory>[];
      for (final raw in rawCategories) {
        if (raw is! Map) continue;
        final category = MacCmsCategory.fromJson(jsonMap(raw));
        if (category.id.isNotEmpty && category.name.isNotEmpty) {
          parsedCategories.add(category);
        }
      }
      if (parsedCategories.isNotEmpty) {
        _cachedCategories = List<VideoCategory>.unmodifiable(parsedCategories);
      }
    }

    final rawListValue = payload['list'];
    if (rawListValue is! List) {
      return Res(
        null,
        errorMessage: jsonString(
          payload['msg'],
          fallback: '哔咔动漫列表响应结构错误',
        ),
      );
    }

    final items = <UnifiedVideoItem>[];
    for (final raw in rawListValue) {
      if (raw is! Map) continue;
      final item = macCmsVideoItemFromJson(jsonMap(raw));
      if (item.id.isEmpty && item.title.isEmpty) continue;
      items.add(item);
    }
    if (rawListValue.isNotEmpty && items.isEmpty) {
      return const Res(null, errorMessage: '哔咔动漫列表项目解析失败');
    }

    final explicitTotal = jsonInt(payload['total'], fallback: -1);
    final pageCount = jsonInt(payload['pagecount'], fallback: -1);
    final limit = jsonInt(payload['limit'], fallback: 20);
    final total = explicitTotal >= 0
        ? explicitTotal
        : (pageCount > 0 && limit > 0
              ? pageCount * limit
              : (rawListValue.length >= 20
                    ? normalizedPage * 20 + 1
                    : (normalizedPage - 1) * 20 + rawListValue.length));

    return Res((
      items: items,
      total: total,
      categories: _cachedCategories,
    ));
  }

  /// Fetches MacCMS video detail and multi-line / multi-episode playlists (`ac=detail`).
  Future<Res<UnifiedVideoDetail>> getVideoDetail(String vodId) async {
    final cleanId = vodId.trim();
    if (cleanId.isEmpty) {
      return const Res(null, errorMessage: '视频 ID 不能为空');
    }

    final res = await _getJson(<String, String>{
      'ac': 'detail',
      'ids': cleanId,
    });
    if (res.error) return Res(null, errorMessage: res.errorMessage);
    final payload = res.data;
    final rawList = payload['list'];
    if (rawList is! List || rawList.isEmpty) {
      return Res(
        null,
        errorMessage: jsonString(payload['msg'], fallback: '未找到视频详情'),
      );
    }

    for (final raw in rawList) {
      if (raw is! Map) continue;
      final detail = macCmsVideoDetailFromJson(jsonMap(raw));
      if (detail.id.isNotEmpty || detail.title.isNotEmpty) {
        return Res(detail);
      }
    }
    return const Res(null, errorMessage: '视频详情数据格式错误');
  }
}
