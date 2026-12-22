import 'photo_card.dart';

/// 심한 욕설이 있어 보낼 수 없다.
class BadWords implements Exception {
  const BadWords();
}

/// 앞면이나 뒷면의 글에 심한 욕설이 있으면 [BadWords].
void checkWords(PhotoCard card) {
  for (final item in [...card.front, ...card.back]) {
    if (item is TextItem && hasBadWords(item.text)) throw const BadWords();
  }
}

/// 남을 심하게 깎아내리는 말만 막는다. 휴대폰 안에서만 보고 어디에도 보내지 않는다.
///
/// 평범한 말이 막히는 쪽이 더 나빠서, 헷갈리는 말("날씨 발표", "시발점", "병신년")은
/// 막지 않는다.
bool hasBadWords(String text) => _words.hasMatch(text.toLowerCase());

/// 글자 사이에 숫자나 기호를 끼워도 찾는다. 빈칸은 다른 낱말일 수 있어 건너뛰지 않는다.
const _gap = r'[^\p{L}\s]*';

final _words = RegExp(
  [
    '(?<![가-힣])[개아야이]?씨$_gap[발팔빨]',
    '(?<![가-힣])[개아야이]?시$_gap발(?![점역지택자음된되])',
    '(?<![가-힣])ㅅ$_gapㅂ(?![ㄱ-ㅎ])',
    // '질병신고', '간병신청'처럼 다른 낱말의 가운데인 것은 넘긴다.
    '(?<![가-힣])(?:야?이|[개야])?병$_gap신(?![년고청])',
    '(?<![ㄱ-ㅎ])ㅂ$_gapㅅ(?![ㄱ-ㅎ])',
    '개$_gap[새색]$_gap끼',
    '좆',
    '(?<![가-힣])니$_gap[애에]$_gap미',
    '느$_gap금$_gap마',
    '엠$_gap창',
    '창$_gap녀(?!석)',
    r'\b(mother)?f+u+c+k+(er|ers|ing|ed|s|face|you)?\b',
    r'\bc+u+n+t+s?\b',
    r'\bn+i+g+g+(er|a)s?\b',
    r'\bf+a+g+g+o+t+s?\b',
    r'\bwhores?\b',
    r'\bkill yourself\b',
  ].join('|'),
  unicode: true,
);
