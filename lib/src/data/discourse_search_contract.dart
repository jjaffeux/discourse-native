import '../models/found_group.dart';
import '../models/found_hashtag.dart';
import '../models/search_results.dart';

const int maximumDiscourseSearchTermLength = 2048;
const int maximumDiscourseHashtagsPerRequest = 20;
const List<String> defaultDiscourseHashtagOrder = ['category', 'tag'];

void validateAutocompleteRequest(String term, int limit, int maximumResults) {
  if (term.length > maximumDiscourseSearchTermLength) {
    throw ArgumentError(
      'Autocomplete terms must be at most '
      '$maximumDiscourseSearchTermLength characters.',
    );
  }
  if (limit < 1 || limit > maximumResults) {
    throw RangeError.range(limit, 1, maximumResults, 'limit');
  }
}

abstract interface class ShellSearchApi {
  Future<SearchResults> searchPosts({
    required String siteUrl,
    required String term,
    String? typeFilter,
    int? topicId,
    bool searchForId = false,
    String? restrictToArchetype,
    String? apiKey,
    String? clientId,
  });

  Future<FoundUsersAndGroups> searchMentions({
    required String siteUrl,
    required String term,
    int? topicId,
    int limit = 7,
    String? apiKey,
    String? clientId,
  });

  Future<FoundUsersAndGroups> searchUsersAndGroups({
    required String siteUrl,
    required String term,
    int limit = 6,
    String? apiKey,
    String? clientId,
  });

  Future<List<FoundHashtag>> searchHashtags({
    required String siteUrl,
    required String term,
    List<String> order = defaultDiscourseHashtagOrder,
    String? apiKey,
    String? clientId,
  });

  Future<List<String>> recentSearches({
    required String siteUrl,
    required String apiKey,
    String? clientId,
  });
}
