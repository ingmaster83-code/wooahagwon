# frozen_string_literal: true
# 과목 × 지역 학원비(교습비) 비교 페이지. 교육청에 교습비를 등록한 곳만 모아 단계별 금액과 학원별 가격표를 보여준다.
# cat_site.rb 의 과목 분류(SUBJECTS, subjects_of, fees_of)를 그대로 쓴다.
require_relative 'cat_site'

module WooaFee
  MIN_CITY = 3
  MIN_DONG = 5
  CAP = 60

  # 항목 이름 → 단계. 한 항목이 여러 단계에 걸리면 모두 센다.
  LEVELS = [
    ['유치·유아', /유치|유아|[5-7]세/],
    ['초등', /초등|초[1-6]/],
    ['중등', /중등|중학|중[1-3]/],
    ['고등', /고등|고[1-3]|수능/],
    ['성인·일반', /성인|일반부|직장인/],
    ['바이엘', /바이엘/],
    ['체르니100', /체르니\s*100/],
    ['체르니30', /체르니\s*30/],
    ['체르니40', /체르니\s*40/],
    ['초급', /초급/],
    ['중급', /중급/],
    ['고급', /고급/],
    ['입시', /입시/]
  ].freeze

  BANDS = [
    ['10만원 미만', 0, 100_000],
    ['10만~15만원', 100_000, 150_000],
    ['15만~20만원', 150_000, 200_000],
    ['20만~30만원', 200_000, 300_000],
    ['30만~50만원', 300_000, 500_000],
    ['50만원 이상', 500_000, 100_000_000]
  ].freeze

  def self.median(values)
    return 0 if values.empty?

    v = values.sort
    v.size.odd? ? v[v.size / 2] : ((v[v.size / 2 - 1] + v[v.size / 2]) / 2.0).round(-2).to_i
  end

  def self.won(n)
    "#{WooaHub.comma(n.to_i)}원"
  end

  def self.noun(cat)
    cat == '독서실' ? '독서실 이용료' : "#{cat} 학원비"
  end

  class Generator < Jekyll::Generator
    safe true
    priority :lowest

    def generate(site)
      raw = site.data['aca_all']
      return unless raw&.any?

      @site = site
      @tree = {} # 과목 => 시도 => 시군구 => [item]
      raw.each do |r|
        fees = WooaCatSite.fees_of(r['fee'])
        next if fees.empty? || r['sigungu'].to_s.empty? || r['doShort'].to_s.empty?

        cats = WooaCatSite.subjects_of(r, fees)
        cats.each do |cat|
          rx = WooaCatSite::SUBJECTS[cat][2]
          own = fees.select { |n, _| n =~ rx }
          own = fees if own.empty? && cats.size == 1
          next if own.empty?

          tel = r['tel'].to_s
          item = { name: r['name'], dong: r['dong'].to_s, addr: r['addr'].to_s, phone: tel.include?('0000-0000') ? '' : tel,
                   kind: r['kind'].to_s, fees: own, rep: WooaFee.median(own.map { |_, v| v }) }
          (((@tree[cat] ||= {})[r['doShort']] ||= {})[r['sigungu']] ||= []) << item
        end
      end

      @urls = {}
      @made = 0
      @tree.each_key { |cat| cat_pages(cat) }
      index_page
      link_from_cat_pages
      Jekyll.logger.info 'FeeGenerator:', "과목×지역 학원비 페이지 #{@made}개"
    end

    private

    def slug(cat)
      WooaCatSite::SUBJECTS[cat][0]
    end

    def dir_for(cat, sido = nil, city = nil, dong = nil)
      ['fee', slug(cat), sido, city && WooaHub.slugify(city), dong && WooaHub.slugify(dong)].compact.join('/')
    end

    def url_for(*args)
      "/#{dir_for(*args)}/"
    end

    def real_dong?(d)
      !d.to_s.empty? && !d.to_s.start_with?('기타')
    end

    def items_of(cat, sido = nil, city = nil)
      return @tree[cat].values.flat_map(&:values).flatten(1) unless sido
      return @tree[cat][sido].values.flatten(1) unless city

      @tree[cat][sido][city]
    end

    def cat_pages(cat)
      all = items_of(cat)
      return if all.size < MIN_CITY

      noun = WooaFee.noun(cat)
      nat = WooaFee.median(all.map { |i| i[:rep] })
      sidos = @tree[cat].keys.map { |s| [s, items_of(cat, s)] }.select { |_, l| l.size >= MIN_DONG }
      page(cat, [], all, nil,
           [['시도별 중간값', sidos.sort_by { |_, l| -l.size }.map { |s, l| [s, WooaFee.won(WooaFee.median(l.map { |i| i[:rep] })), url_for(cat, s)] }]])

      sidos.each do |sido, list|
        cities = @tree[cat][sido].select { |_, l| l.size >= MIN_CITY }
        med = WooaFee.median(list.map { |i| i[:rep] })
        page(cat, [sido], list, ['전국', nat],
             [['시군구별 중간값', cities.sort.map { |c, l| [c, WooaFee.won(WooaFee.median(l.map { |i| i[:rep] })), url_for(cat, sido, c)] }]])

        cities.each do |city, sub|
          dongs = sub.select { |i| real_dong?(i[:dong]) }.group_by { |i| i[:dong] }.select { |_, l| l.size >= MIN_DONG }
          others = cities.reject { |c, _| c == city }.sort_by { |_, l| -l.size }.first(20)
          blocks = []
          blocks << ["#{city} 동네별 중간값", dongs.sort_by { |_, l| -l.size }.map { |d, l| [d, WooaFee.won(WooaFee.median(l.map { |i| i[:rep] })), url_for(cat, sido, city, d)] }] unless dongs.empty?
          blocks << ["#{sido} 다른 시군구 #{noun}", others.map { |c, l| [c, WooaFee.won(WooaFee.median(l.map { |i| i[:rep] })), url_for(cat, sido, c)] }] unless others.empty?
          page(cat, [sido, city], sub, [sido, med], blocks)

          city_med = WooaFee.median(sub.map { |i| i[:rep] })
          dongs.each do |dong, l|
            near = dongs.reject { |d, _| d == dong }.map { |d, x| [d, WooaFee.won(WooaFee.median(x.map { |i| i[:rep] })), url_for(cat, sido, city, d)] }
            page(cat, [sido, city, dong], l, [city, city_med], near.empty? ? [] : [["#{city} 다른 동네", near]])
          end
        end
      end
    end

    def level_rows(list)
      WooaFee::LEVELS.filter_map do |label, rx|
        reps = list.filter_map do |i|
          v = i[:fees].select { |n, _| n =~ rx }.map { |_, x| x }
          WooaFee.median(v) unless v.empty?
        end
        next if reps.size < 3

        s = reps.sort
        [label, reps.size, WooaFee.median(reps), s[s.size / 4], s[s.size * 3 / 4]]
      end
    end

    def page(cat, parts, list, parent, blocks)
      sido, city, dong = parts
      noun = WooaFee.noun(cat)
      place = dong ? "#{city} #{dong}" : city || sido || '전국'
      reps = list.map { |i| i[:rep] }.sort
      med = WooaFee.median(reps)
      q1 = reps[reps.size / 4]
      q3 = reps[reps.size * 3 / 4]
      levels = level_rows(list)

      lead = +"#{place}에서 #{cat == '독서실' ? '이용료' : "#{cat} 교습비"}를 교육청에 등록한 곳은 #{WooaHub.comma(list.size)}곳이고, 대표 금액의 중간값은 #{WooaFee.won(med)}입니다."
      lead << " 가운데 절반은 #{WooaFee.won(q1)}에서 #{WooaFee.won(q3)} 사이입니다." if reps.size >= 8
      if parent && parent[1].positive?
        diff = ((med.to_f / parent[1] - 1) * 100).round
        lead << (diff.abs < 3 ? " #{parent[0]} 중간값(#{WooaFee.won(parent[1])})과 비슷한 수준입니다." : " #{parent[0]} 중간값(#{WooaFee.won(parent[1])})보다 #{diff.abs}% #{diff.positive? ? '높습니다' : '낮습니다'}.")
      end

      body = +%(<nav class="breadcrumb"><a href="/">홈</a><span>›</span><a href="/fee/">학원비</a>)
      names = [cat, sido, city, dong].compact
      names.each_with_index do |label, i|
        body << '<span>›</span>'
        body << (i < names.size - 1 ? %(<a href="#{url_for(cat, *parts.first(i))}">#{WooaHub.h(label)}</a>) : %(<span>#{WooaHub.h(label)}</span>))
      end
      body << '</nav>'
      sub = [sido && city ? sido : nil, "공개 #{WooaHub.comma(list.size)}곳", "중간값 #{WooaFee.won(med)}"].compact.join(' · ')
      body << %(<div class="hub-header"><h1>#{WooaHub.h("#{place} #{noun}")}</h1><p>#{WooaHub.h(sub)}</p></div>)
      body << %(<p class="hub-lead">#{WooaHub.h(lead)}</p>)
      body << WooaHub::AD

      unless levels.empty?
        body << %(<div class="hub-section"><h2>#{WooaHub.h("#{place} 단계별 #{cat == '독서실' ? '이용료' : '교습비'}")}</h2><div class="hub-table-wrap"><table class="hub-table"><thead><tr><th>단계</th><th>등록한 곳</th><th>중간값</th><th>가운데 절반</th></tr></thead><tbody>)
        levels.each { |l, n, m, a, b| body << "<tr><td>#{WooaHub.h(l)}</td><td>#{WooaHub.comma(n)}곳</td><td><b>#{WooaFee.won(m)}</b></td><td>#{WooaFee.won(a)} ~ #{WooaFee.won(b)}</td></tr>" }
        body << '</tbody></table></div></div>'
      end

      bands = WooaFee::BANDS.filter_map do |label, lo, hi|
        n = reps.count { |v| v >= lo && v < hi }
        [label, n] if n.positive?
      end
      if list.size >= 8
        body << %(<div class="hub-section"><h2>금액대별 분포</h2><div class="hub-table-wrap"><table class="hub-table"><thead><tr><th>대표 금액</th><th>곳</th><th>비율</th></tr></thead><tbody>)
        bands.each { |l, n| body << "<tr><td>#{l}</td><td>#{WooaHub.comma(n)}곳</td><td>#{(n * 100.0 / list.size).round}%</td></tr>" }
        body << '</tbody></table></div></div>'
      end

      blocks.each do |title, links|
        next if links.empty?

        body << %(<div class="hub-section"><h2>#{WooaHub.h(title)}</h2>#{WooaHub.chips(links.map { |a, b, u| [a, b, u] })}</div>)
      end

      # 전국·시도 페이지는 목록이 너무 커서 학원별 표는 시군구·동네에서만 보여준다
      if city
        shown = list.sort_by { |i| [i[:rep], i[:name].to_s] }.first(CAP)
        body << %(<div class="hub-section"><h2>#{WooaHub.h("#{place} 학원별 #{cat == '독서실' ? '이용료' : '교습비'} (낮은 순)")}</h2><div class="hub-table-wrap"><table class="hub-table"><thead><tr><th>학원</th><th>등록 항목</th><th>대표 금액</th></tr></thead><tbody>)
        shown.each_with_index do |i, n|
          fees = i[:fees].first(4).map { |name, v| "#{WooaHub.h(name)} #{WooaFee.won(v)}" }
          fees << "외 #{i[:fees].size - 4}개" if i[:fees].size > 4
          info = [real_dong?(i[:dong]) ? i[:dong] : nil, i[:kind], i[:phone].empty? ? nil : i[:phone]].compact.reject(&:empty?)
          body << "<tr><td><b>#{WooaHub.h(i[:name])}</b><br><small>#{WooaHub.h(info.join(' · '))}</small></td><td><small>#{fees.join('<br>')}</small></td><td><b>#{WooaFee.won(i[:rep])}</b></td></tr>"
          body << %(</tbody></table></div>#{WooaHub::AD}<div class="hub-table-wrap"><table class="hub-table"><tbody>) if n == 29 && shown.size > 30
        end
        body << '</tbody></table></div>'
        body << %(<p class="hub-note">전체 #{WooaHub.comma(list.size)}곳 중 금액이 낮은 #{shown.size}곳을 보여줍니다.</p>) if list.size > shown.size
        body << '</div>'
        cat_dir = ['cat', slug(cat), sido, WooaHub.slugify(city), dong && WooaHub.slugify(dong)].compact.join('/')
        @urls[cat_dir] = [url_for(cat, *parts), "#{place} #{noun} 비교"]
      else
        cat_dir = ['cat', slug(cat), sido].compact.join('/')
        @urls[cat_dir] = [url_for(cat, *parts), "#{place} #{noun} 비교"]
      end

      pairs = [["#{place} #{noun}는 보통 얼마인가요?", "교육청에 등록된 #{WooaHub.comma(list.size)}곳의 대표 금액 중간값은 #{WooaFee.won(med)}입니다. 수업 시간·횟수·학년에 따라 달라지므로 실제 금액은 학원에 확인하세요."]]
      pairs << ['중간에 그만두면 환불받을 수 있나요?', '학원법 시행령의 교습비 반환 기준에 따라, 교습 시작 전에는 전액, 총 교습시간의 3분의 1이 지나기 전에는 3분의 2, 2분의 1이 지나기 전에는 절반을 돌려받습니다. 2분의 1이 지나면 해당 달은 반환되지 않고, 남은 달의 교습비는 전액 반환 대상입니다.']
      pairs << ['등록된 교습비보다 더 받을 수 있나요?', '학원은 교육청에 등록한 교습비를 게시하고 그 범위에서 받아야 합니다. 초과 징수가 의심되면 관할 교육지원청에 문의할 수 있습니다.']
      body << WooaHub.faq(pairs)
      body << %(<p class="hub-note">나이스(NEIS) 교육정보 개방포털의 교습비 등록 자료 기준입니다. 대표 금액은 학원별 해당 과목 항목의 중간값이며, 교습 시간과 횟수가 서로 달라 단순 비교에는 한계가 있습니다. 교습비를 등록하지 않은 곳은 포함되지 않습니다.</p>)

      area = sido ? [sido, city, dong].compact.join(' ') : '전국'
      title = "#{place} #{noun} - 중간값 #{WooaFee.won(med)} (#{WooaHub.comma(list.size)}곳 비교)"
      desc = "#{area} #{noun}: 교습비를 공개한 #{WooaHub.comma(list.size)}곳의 중간값 #{WooaFee.won(med)}. 단계별 금액과 학원별 교습비를 비교하세요."
      @site.pages << WooaHub::Page.new(@site, dir_for(cat, *parts), title, desc[0, 155], body)
      @made += 1
    end

    def index_page
      body = +%(<nav class="breadcrumb"><a href="/">홈</a><span>›</span><span>학원비</span></nav>)
      body << %(<div class="hub-header"><h1>과목별 학원비 비교</h1><p>교육청 등록 교습비 기준</p></div>)
      body << %(<p class="hub-lead">과목을 고르면 시도, 시군구, 동네별 교습비 중간값과 학원별 금액을 볼 수 있습니다.</p>)
      body << WooaHub::AD
      rows = @tree.keys.map { |c| [c, items_of(c)] }.select { |_, l| l.size >= MIN_CITY }.sort_by { |_, l| -l.size }
      body << WooaHub.chips(rows.map { |c, l| [WooaFee.noun(c), WooaFee.won(WooaFee.median(l.map { |i| i[:rep] })), url_for(c)] })
      @site.pages << WooaHub::Page.new(@site, 'fee', '과목별 학원비 비교 - 시군구·동네별 교습비', '영어·수학·피아노·미술 등 과목별 학원비를 시군구와 동네별로 비교합니다. 교육청 등록 교습비 기준.', body)
      @made += 1
    end

    # 같은 과목·지역의 학원 목록 페이지에서 학원비 페이지로 연결한다
    def link_from_cat_pages
      @site.pages.each do |pg|
        next unless pg.is_a?(WooaHub::Page)

        url, label = @urls[pg.instance_variable_get(:@dir).to_s.sub(%r{\A/}, '').sub(%r{/\z}, '')]
        next unless url

        link = %(<p class="hub-note"><a href="#{WooaHub.h(url)}">💰 #{WooaHub.h(label)} →</a></p>)
        pg.content = pg.content.sub(WooaHub::AD) { link + WooaHub::AD }
      end
    end
  end
end
