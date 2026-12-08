# frozen_string_literal: true
# 우아학원: 과목 × 지역 목록 페이지
require_relative 'cat_pages'

module WooaCatSite
  # 과목 => [slug, 표시명, 판별식]
  SUBJECTS = {
    '영어' => ['english', '영어학원', /영어|잉글리|english/i],
    '수학' => ['math', '수학학원', /수학|math/i],
    '국어·논술' => ['korean', '국어·논술학원', /(?<![외중한영본모])국어|논술|독서토론/],
    '과학' => ['science', '과학학원', /과학|물리|화학/],
    '보습' => ['general', '보습학원', /\A보습/],
    '피아노' => ['piano', '피아노학원', /피아노|piano/i],
    '미술' => ['art', '미술학원', /미술|드로잉|화실/],
    '실용음악' => ['music', '실용음악학원', /실용음악|보컬|드럼|작곡|통기타|일렉/],
    '현악·관악' => ['strings', '바이올린·플루트 학원', /바이올린|첼로|플루트|플룻|색소폰|클라리넷/],
    '발레·무용' => ['ballet', '발레·무용학원', /발레|무용/],
    '댄스' => ['dance', '댄스학원', /댄스|dance/i],
    '코딩·컴퓨터' => ['coding', '코딩·컴퓨터학원', /코딩|컴퓨터|정보처리|소프트웨어|로봇/],
    '중국어' => ['chinese', '중국어학원', /중국어/],
    '일본어' => ['japanese', '일본어학원', /일본어|일어(?!나)/],
    '독서실' => ['studyroom', '독서실', /독서실/],
    '바둑' => ['baduk', '바둑학원', /바둑/],
    '서예' => ['calligraphy', '서예학원', /서예|캘리/],
    '스피치' => ['speech', '스피치·웅변학원', /스피치|웅변|화술/],
    '요리·제과' => ['cooking', '요리·제과학원', /요리|제과|제빵|조리/],
    '바리스타' => ['barista', '바리스타학원', /바리스타|커피|소믈리에/],
    '미용' => ['beauty', '미용학원', /(?<!애견)(?<!반려동물)미용|네일|메이크업|헤어/],
    '애견미용' => ['petgrooming', '애견미용학원', /애견|반려동물|펫미용/],
    '간호조무사' => ['nursing', '간호조무사학원', /간호조무/]
  }.freeze

  FEE_RX = /\s*([^:]+?):(\d+)(?:,|\z)/.freeze

  def self.fees_of(text)
    text.to_s.scan(FEE_RX).map { |n, v| [n.strip, v.to_i] }.select { |_, v| v >= 10_000 && v <= 3_000_000 }
  end

  def self.subjects_of(row, fees)
    hay = [row['name'], row['course'], *fees.map(&:first)].join(' ')
    cats = SUBJECTS.filter_map do |cat, (_, _, rx)|
      target = cat == '보습' ? row['course'].to_s : hay
      cat if target =~ rx
    end
    cats << '독서실' if row['realm'] == '독서실' && !cats.include?('독서실')
    cats << '미술' if row['course'] == '미술' && !cats.include?('미술')
    cats
  end

  class Generator < Jekyll::Generator
    safe true
    priority :low

    def generate(site)
      raw = site.data['aca_all']
      return unless raw&.any?

      items = raw.map do |r|
        fees = WooaCatSite.fees_of(r['fee'])
        tel = r['tel'].to_s
        { name: r['name'], cats: WooaCatSite.subjects_of(r, fees), sido: r['doShort'], city: r['sigungu'].to_s,
          dong: r['dong'].to_s, addr: r['addr'], phone: tel.include?('0000-0000') ? '' : tel,
          sub: [r['kind'], r['course']].compact.reject(&:empty?).join(' · '),
          extra: fees.first(3).map { |n, v| "#{n} #{WooaHub.comma(v)}원" }.join(' / '),
          fees: fees, kind: r['kind'].to_s }
      end

      builder = WooaCat::Builder.new(site, items, conf)
      n = builder.build
      site.pages.each do |page|
        sido = page.data['doShort']
        next unless sido && %w[do sigungu dong].include?(page.data['layout'])

        city = page.data['layout'] == 'do' ? nil : page.data['sigungu']
        dong = page.data['layout'] == 'dong' ? page.data['dongName'] : nil
        page.data['catLinks'] = builder.links_for(sido, city, dong)
      end
      Jekyll.logger.info 'CatGenerator:', "과목×지역 페이지 #{n}개"
    end

    private

    def conf
      {
        slugs: SUBJECTS.to_h { |c, v| [c, v[0]] },
        labels: SUBJECTS.to_h { |c, v| [c, v[1]] },
        title_tail: '수강료·위치',
        index_title: '과목별 학원 찾기',
        index_lead: '과목을 고르면 전국 학원·교습소를 시도, 시군구, 동네별로 나눠 수강료와 함께 볼 수 있습니다.',
        source: '나이스(NEIS) 교육정보 개방포털 공공데이터 기준입니다. 과목 분류는 학원명·교습과정·교습비 항목의 단어로 나눈 것이라 실제와 다를 수 있습니다. 수강료와 운영 여부는 학원에 확인하세요.',
        stats: method(:stats),
        faq: [
          ['표시된 교습비는 한 달 금액인가요?', '교육청에 등록된 교습비 항목입니다. 교습 시간과 횟수가 학원마다 달라 금액만으로 비교하기는 어렵습니다.'],
          ['학원을 등록하기 전에 확인할 것은?', '교육청 등록 여부, 교습비와 환불 규정, 교습 시간, 통학 안전을 확인하세요.']
        ]
      }
    end

    def stats(list, cat)
      rx = SUBJECTS[cat][2]
      mids = list.filter_map do |i|
        own = i[:fees].select { |n, _| n =~ rx }
        own = i[:fees] if own.empty? && i[:cats].size == 1
        values = own.map { |_, v| v }.sort
        [values[values.size / 2], i[:name]] unless values.empty?
      end
      lines = []
      if mids.size >= 3
        v = mids.map(&:first).sort
        lines << "#{SUBJECTS[cat][0] == 'studyroom' ? '이용료' : '교습비'} 중간값: 약 #{WooaHub.comma(v[v.size / 2])}원 (교습비를 등록한 #{WooaHub.comma(v.size)}곳 기준)"
        lines << "가운데 절반의 범위: #{WooaHub.comma(v[v.size / 4])}원 ~ #{WooaHub.comma(v[v.size * 3 / 4])}원" if v.size >= 8
      end
      kinds = WooaHub.tally(list.map { |i| i[:kind] })
      lines << "시설 구분: #{kinds.first(3).map { |k, n| "#{k} #{WooaHub.comma(n)}곳" }.join(', ')}" unless kinds.empty?
      return '' if lines.empty?

      %(<ul class="hub-facts">#{lines.map { |l| "<li>#{WooaHub.h(l)}</li>" }.join}</ul>)
    end
  end
end
