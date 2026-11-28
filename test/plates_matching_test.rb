# frozen_string_literal: true

require "test_helper"

module Vehicles
  # Strictness is the dataset's `matching:` key (the plates spec §2.7), and the
  # Spanish cases are the shapes CarHey's production fleet actually holds
  # (aggregate shape masks from the 2026-11-10 dry run, filled with made-up
  # serials; no real plate is in this file).
  class PlatesMatchingTest < TestCase
    def test_strict_is_read_from_matching_never_inferred_from_regex_strict
      Vehicles.plates.flat_map(&:series).each do |series|
        assert_equal series.matching != "recall-only", series.strict?, series.id
      end
    end

    def test_strict_series_without_a_strict_twin_are_strict
      # pt-national-2020 has no regex_strict: its regex IS the grammar.
      # Until 0.9.2 it answered strict? == false (2 of CarHey's 3 PT cars).
      match = Vehicles.plate("AA-12-BB", jurisdiction: :pt)

      assert_predicate match, :strict?
      assert_equal "pt-national-2020", match.best.id

      assert_predicate Vehicles.plate("CD-123-45", jurisdiction: :es), :strict?
    end

    def test_recall_only_series_stay_shape_hits
      # es-provincial-numeric (1900-1971) is a deliberately wide union.
      %w[M-123456 ABC1234].each do |typed|
        match = Vehicles.plate(typed, jurisdiction: :es)

        assert_predicate match, :valid?, typed
        refute_predicate match, :strict?, typed
        assert_equal "es-provincial-numeric", match.best.id
      end
    end

    SPANISH_STRICT = {
      "1234BCD" => "es-national-2000", "1234 bcd" => "es-national-2000", "0000BBB" => "es-national-2000",
      "M-1234-AB" => "es-provincial", "PM1234A" => "es-provincial", "GE1234AE" => "es-provincial",
      "SS1234Z" => "es-provincial", "LO1234BC" => "es-provincial", "CS1234AB" => "es-provincial",
      "GC1234AA" => "es-provincial", "TF1234B" => "es-provincial", "BI1234CD" => "es-provincial",
      "H1234BCD" => "es-historic-1999", "P1234BCD" => "es-temporary-private-1999",
      "S1234BCD" => "es-temporary-company-unregistered-1999", "V1234BCD" => "es-temporary-company-registered-1999",
      "V1234BC" => "es-provincial", "T1234BCD" => "es-tourist-1999",
      "C1234BCD" => "es-moped-1999", "R1234BCD" => "es-trailer-1999", "E1234BCD" => "es-special-vehicles-1999"
    }.freeze

    def test_spanish_series_carhey_holds
      SPANISH_STRICT.each do |typed, series|
        match = Vehicles.plate(typed, jurisdiction: :es)

        assert_predicate match, :strict?, typed
        assert_equal series, match.best.id, typed
      end
    end

    # Every non-plate shape in CarHey's ES column: none is a Spanish plate.
    SPANISH_NOT_PLATES = %w[
      1234ABC 1234BCQ 1234 1234BC 123BCD 12345BCD 1234B 1234BCDF AB12CD BCDF123 ABCDEF123 ABCDEFGHIJ
      XX1234AB QQ1234B
    ].freeze

    def test_shapes_spain_does_not_issue
      SPANISH_NOT_PLATES.each do |typed|
        refute_predicate Vehicles.plate(typed, jurisdiction: :es), :strict?, typed
      end
    end

    def test_near_misses_name_the_series_whose_alphabet_was_broken
      # The classic: the 2000 shape with vowels (CarHey's own placeholder
      # read "1234ABC" for months).
      match = Vehicles.plate("1234 ABC", jurisdiction: :es)

      refute_predicate match, :valid?
      assert_equal ["es-national-2000"], match.near_misses.map(&:id)
      assert_equal %w[A E I O U Ñ Q], match.jurisdiction.charset["excluded_letters"]

      assert_equal ["es-national-2000"], Vehicles.plate("1234BCQ", jurisdiction: :es).near_misses.map(&:id)
      assert_empty Vehicles.plate("1234BCD", jurisdiction: :es).near_misses # a hit is never a near miss
      assert_empty Vehicles.plate("1234", jurisdiction: :es).near_misses # no shape at all
      assert_empty Vehicles.plate("1234ABC", jurisdiction: :atlantis).near_misses
    end

    def test_template_series_prefers_the_strict_hit
      # "CD123456" fits the diplomatic series (strict) AND the 1900-1971
      # numeric catch-all (recall-only, class standard). It is drawn as the
      # diplomatic plate, never as a provincial one.
      found = Vehicles.plate("CD123456", jurisdiction: :es)

      assert_equal "es-diplomatic-cd-1999", Plates.template_series(found).id

      assert_equal "es-national-2000", Plates.template_series(Vehicles.plate("1234BCD", jurisdiction: :es)).id
      assert_equal "es-provincial-numeric", Plates.template_series(Vehicles.plate("M123456", jurisdiction: :es)).id
    end

    def test_near_misses_follow_the_broken_series_not_a_fixed_alphabet
      # An unknown province code is a near miss of es-provincial, and carries
      # no excluded letter: a form must not blame vowels for it.
      match = Vehicles.plate("XX1234BC", jurisdiction: :es)

      assert_equal ["es-provincial"], match.near_misses.map(&:id)
      assert_nil match.near_misses.first.letters # province codes, not a letter set, are what failed

      # The national series enumerates its letters, so a form can tell the
      # alphabet was the problem.
      national = Vehicles.plate("1234ABC", jurisdiction: :es).near_misses.first

      assert_equal %w[B C D F G H J K L M N P R S T V W X Y Z], national.letters
    end

    def test_formatted_never_invents_an_ambiguous_split
      # Variable-width groups: "CD12345" is CD-123-45 or CD-1234-5; the bare
      # serial cannot say which, so it comes back as stored.
      assert_equal "CD12345", Vehicles.plate("CD12345", jurisdiction: :es).formatted
      # Fills the representative CD-999-999, and is still ambiguous.
      assert_equal "CD123456", Vehicles.plate("CD-12-3456", jurisdiction: :es).formatted
      assert_equal "M-1234-AB", Vehicles.plate("M1234AB", jurisdiction: :es).formatted
      assert_equal "BI-1234-C", Vehicles.plate("BI1234C", jurisdiction: :es).formatted
      assert_equal "M-123456", Vehicles.plate("M123456", jurisdiction: :es).formatted
    end

    # 0.9.2: one reason code per answer (the API emits the same strings), and
    # passenger eligibility per series — what CarHey derived by hand.
    def test_reason_says_why
      {
        "1234 BCD" => :ok, "M-1234-AB" => :ok, "1234 ABC" => :excluded_letters,
        "12345" => :bad_shape, "---" => :empty
      }.each { |plate, reason| assert_equal reason, Vehicles.plate(plate, jurisdiction: :es).reason, plate }
      assert_equal :unknown_jurisdiction, Vehicles.plate("1234 BCD", jurisdiction: :zz).reason
      assert_equal %w[A], Vehicles.plate("1234 ABC", jurisdiction: :es).excluded_letters
    end

    def test_a_recall_only_hit_is_unverifiable
      match = Vehicles.plate("XX1234", jurisdiction: :es)

      assert_predicate match, :valid?
      assert_equal :unverifiable, match.reason
    end

    def test_passenger_eligibility_per_series
      assert_predicate Vehicles.plate("1234 BCD", jurisdiction: :es), :passenger?
      refute_predicate Vehicles.plate("R-1234-BCD", jurisdiction: :es), :passenger? # trailer
      refute_predicate Vehicles.plate("E-1234-BCD", jurisdiction: :es), :passenger? # tractor/machine
      assert_equal :ok, Vehicles.plate("R-1234-BCD", jurisdiction: :es).reason      # valid, just not passenger
      refute_predicate Vehicles.plate("1234 ABC", jurisdiction: :es), :passenger?
      trailer = Vehicles.plates(:es).series.find { |s| s.klass == "trailer" }

      refute_predicate trailer, :passenger?
    end

    # China, verified against GA 36-2018 and its two amendments (dataset
    # #440). Inputs are the Latin+digit remainder a consumer matches after
    # splitting the Han characters off; serials are the standard's own
    # specimens or made up. Assertions read the hit SET, not `best`: several
    # Chinese classes share a shape, and ranking is out of scope here.
    def test_china_new_energy_letter_positions
      # 表 6 (as amended 2026-02-28): small NEV, letter FIRST, from D A B C E
      # P Q R S T / F G H J K L M N, second position letter or digit.
      %w[AD12345 AF12345 ADF1234 AP12345 AN12345].each do |typed|
        match = Vehicles.plate(typed, jurisdiction: :cn)

        assert_predicate match, :strict?, typed
        assert_equal ["cn-nev-small-2016"], match.series.map(&:id), typed
      end
      # 表 5: large NEV, letter SIXTH, from D A B C E F G H J K only.
      %w[A12345D A12345K].each do |typed|
        assert_equal ["cn-nev-large-2016"], Vehicles.plate(typed, jurisdiction: :cn).series.map(&:id), typed
      end
      # Not NEV grammar: an unassigned first letter, I or O, the small-plate
      # letters (L, P) in the large plate's last position.
      %w[AU12345 AI12345 AD1234O A12345L A12345P].each do |typed|
        refute_predicate Vehicles.plate(typed, jurisdiction: :cn), :strict?, typed
      end
    end

    def test_china_four_and_five_position_serials
      # 表 4: at most two letters anywhere in five positions (sixteen
      # combinations since GA 36-2014, eleven before) — 1+4, 2+5, 3+5 are new.
      %w[AF0236 AF02G6 A12F4G A1F34G].each do |typed|
        match = Vehicles.plate(typed, jurisdiction: :cn)

        assert_predicate match, :strict?, typed
        assert_includes match.series.map(&:id), "cn-small-car-1992", typed
      end
      refute_predicate Vehicles.plate("AFGH36", jurisdiction: :cn), :strict?
      refute_predicate Vehicles.plate("AO0236", jurisdiction: :cn), :strict?
      # Four-position classes (挂 学 警 港/澳 take the fifth cell), now strict.
      four = Vehicles.plate("AF023", jurisdiction: :cn).series.map(&:id)

      assert_includes four, "cn-trailer-1992"
      assert_includes four, "cn-police-car-2007"
      assert_includes Vehicles.plate("ZF023", jurisdiction: :cn).series.map(&:id), "cn-hkmacau-crossborder-2007"
    end

    def test_china_diplomatic_forms_by_era
      # 1992-2018 使014·578 and 2018 224·578使 share the digit shape.
      match = Vehicles.plate("224 578", jurisdiction: :cn)

      assert_predicate match, :strict?
      assert_includes match.series.map(&:id), "cn-embassy-car-2018"
      assert_includes match.series.map(&:id), "cn-embassy-car-1992"
      # 2018 consulate: 3-digit mission number + digit + digit-or-letter.
      assert_includes Vehicles.plate("224-7B", jurisdiction: :cn).series.map(&:id), "cn-consulate-car-2018"
      refute_predicate Vehicles.plate("2247O", jurisdiction: :cn), :strict?
    end

    # India, verified against S.O. 444(E) of 12 June 1989 and its amendments
    # (dataset plates/in-verification). Assertions read the hit SET, not
    # `best`: the ordinary mark is shared by eight series that differ only in
    # colour or period, and ranking is out of scope here. "DL 5C A 0068" is the
    # HSRP Order 2018's own specimen; the other serials are made up.
    def test_india_ordinary_mark_follows_the_state_code_notification
      # Para 2: the first series of an office has NO letter, and the number is
      # "not more than four figures"; Delhi prints a one-digit office number.
      ["MH 12 1234", "MH 12 A 68", "MH12AB1234", "DL 5C A 0068", "DL 3C AB 1234"].each do |typed|
        match = Vehicles.plate(typed, jurisdiction: :in)

        assert_predicate match, :strict?, typed
        assert_includes match.series.map(&:id), "in-standard-hsrp-2004", typed
        assert_includes match.series.map(&:id), "in-rent-a-cab-1989", typed
      end
      # Para 2 again: series letters exclude I and O; an all-zero number is
      # not issued; PN is a misprint in the 1989 English text, not a code.
      ["MH 12 IA 1234", "MH 12 AO 1234", "MH 12 AB 0000", "PN 01 A 1234"].each do |typed|
        ids = Vehicles.plate(typed, jurisdiction: :in).series.map(&:id)

        refute_includes ids, "in-standard-hsrp-2004", typed
        refute_includes ids, "in-standard-1989", typed
      end
    end

    # An everyday private plate resolves to the current HSRP series under the
    # class-then-still-issued ranking (#31): the eight-way colour/period tie
    # is broken by the data's own order, which puts the standard class first.
    def test_india_everyday_plate_best_is_the_current_private_series
      assert_equal "in-standard-hsrp-2004", Vehicles.plate("MH 12 AB 1234", jurisdiction: :in).best.id
    end

    def test_india_state_codes_are_scoped_to_each_series_period
      # TS was Telangana's code 2014-2024: valid on an HSRP-era plate, never
      # on a 1989-2002 one. OR (Orissa) is the reverse.
      ts = Vehicles.plate("TS 09 EA 1234", jurisdiction: :in).series.map(&:id)

      assert_includes ts, "in-standard-hsrp-2004"
      refute_includes ts, "in-standard-1989"
      assert_includes Vehicles.plate("OR 02 A 1234", jurisdiction: :in).series.map(&:id), "in-standard-1989"
      assert_includes Vehicles.plate("TG 09 A 1234", jurisdiction: :in).series.map(&:id), "in-standard-hsrp-2004"
    end

    def test_india_international_organisation_marks
      # G.S.R. 682(E), 29 October 2020: IOD on the rule 76(6) side, IOC on
      # the rule 76(7) side, UN only for United Nations bodies.
      assert_includes Vehicles.plate("99 IOD 1", jurisdiction: :in).series.map(&:id), "in-io-iod-2020"
      assert_includes Vehicles.plate("99 IOC 12", jurisdiction: :in).series.map(&:id), "in-io-ioc-2020"
      assert_includes Vehicles.plate("13 UN 4", jurisdiction: :in).series.map(&:id), "in-un-1995"
      refute_includes Vehicles.plate("99 IOD 1", jurisdiction: :in).series.map(&:id), "in-diplomatic-cd-1989"
    end

    # Hit ranking (fix/plates-best-ordering-by-class): standard class first,
    # within a class a still-issued series before an ended one, then start,
    # then file order. sort_by is not stable, so ties used to be arbitrary.
    def test_best_prefers_the_still_issued_series_within_a_class
      assert_equal "id-private-white-2022", Vehicles.plate("B 1234 ABC", jurisdiction: :id).best.id
      assert_equal "cn-small-car-1992", Vehicles.plate("AF0236", jurisdiction: :cn).best.id
    end

    def test_best_is_deterministic
      %w[AF0236 A0006 B1234ABC].each do |typed|
        juris = typed.start_with?("B") ? :id : :cn
        ids = Array.new(5) { Vehicles.plate(typed, jurisdiction: juris).series.map(&:id) }

        assert_equal 1, ids.uniq.size, typed
      end
    end

    def test_formatted_follows_the_series_the_input_is_typed_as
      # Typed as a matching series prints it: keep that printing.
      assert_equal "BO 86-87", Vehicles.plate("BO 86-87", jurisdiction: :si).formatted
      assert_equal "UVCRNM", Vehicles.plate("UVCRNM", jurisdiction: :"us-id").formatted
      # Typed loosely: `best`'s printing, as before.
      assert_equal "1234 BCD", Vehicles.plate("1234bcd", jurisdiction: :es).formatted
      assert_nil Vehicles.plate("BO 86-87", jurisdiction: :si).suggestion
    end

    # A future end year is still being issued; ended means `ended: true` or an
    # end year before the year read at load (Jurisdiction::RANKING_YEAR).
    def test_ended_reads_the_end_year_against_the_load_year
      jp = Vehicles.plates(:jp).series.to_h { |s| [s.id, s] }
      cn = Vehicles.plates(:cn).series.to_h { |s| [s.id, s] }

      refute Plates::Jurisdiction.ended?(jp.fetch("jp-figure-national-2022")), "end 2027, still issued"
      refute Plates::Jurisdiction.ended?(jp.fetch("jp-figure-expo2027")), "end 2027, still issued"
      assert Plates::Jurisdiction.ended?(cn.fetch("cn-embassy-car-1992")), "end 2018"
    end

    # Cyrillic input is folded (#30) before matching, with this ordering too.
    def test_cyrillic_input_still_matches_with_the_ordering
      ua = Vehicles.plate("АА 1234 ВВ", jurisdiction: :ua)

      assert_predicate ua, :strict?
      assert_equal "ua-standard-2015", ua.best.id
      assert_equal "AA 1234 BB", ua.formatted

      ru = Vehicles.plate("А 123 ВС 77", jurisdiction: :ru)

      assert_predicate ru, :strict?
      assert_equal "ru-standard-1994", ru.best.id
      assert_equal "A 123 BC 77", ru.formatted
    end

    # Korea (verified 2026-11-28, vehiclesdb#443). Korean regexes match the
    # DIGIT SKELETON (the hangul syllable is elided), so these assert which
    # series a skeleton reaches, never which one `best` picks.
    def kr_ids(typed) = Vehicles.plate(typed, jurisdiction: :kr).series.map(&:id)

    # 고시 Art. 5(1): 998-999 is the 긴급자동차 (police, fire) range from
    # 2021-11-01; buses, goods and special vehicles stop at 997.
    # Brazil (dataset plates/br-verification). The Mercosul shape LLLNLNN is
    # shared by six series; the fifth character A-J is the conversion
    # alphabet (Res. CONTRAN 969/2022 Anexo II), so only an A-J plate can
    # reach the two converted series. Made-up serials; ABC1C34 is the
    # instrument's own worked example.
    BRAZIL_CONVERTED = %w[br-mercosul-converted-2018 br-mercosul-motorcycle-converted-2018].freeze

    def test_brazil_fifth_character_gates_the_converted_series
      converted = Vehicles.plate("ABC1C34", jurisdiction: :br).series.map(&:id)

      assert_includes converted, "br-mercosul-standard-2018"
      BRAZIL_CONVERTED.each { |id| assert_includes converted, id }

      native_only = Vehicles.plate("ABC1K34", jurisdiction: :br).series.map(&:id)

      assert_includes native_only, "br-mercosul-standard-2018"
      BRAZIL_CONVERTED.each { |id| refute_includes native_only, id }
    end

    def test_brazil_old_grey_plate_is_its_own_shape
      ["ABC-1234", "ABC1234", "abc 1234"].each do |typed|
        ids = Vehicles.plate(typed, jurisdiction: :br).series.map(&:id)

        assert_includes ids, "br-pnu-standard-1990", typed
        refute(ids.any? { |id| id.start_with?("br-mercosul") }, typed)
      end
      assert_equal "ABC-1234", Vehicles.plate("ABC1234", jurisdiction: :br).formatted
    end

    def test_brazil_two_letter_plates_and_their_struck_pairs
      assert_equal ["br-two-letter-1970"], Vehicles.plate("AB-1234", jurisdiction: :br).series.map(&:id)
      assert_equal ["br-two-letter-motorcycle-1971"], Vehicles.plate("AB123", jurisdiction: :br).series.map(&:id)

      # Decreto 82.925/1978 Anexo V strikes CU, KU and QU from the pairs.
      %w[CU1234 KU1234 QU1234].each do |typed|
        match = Vehicles.plate(typed, jurisdiction: :br)

        refute_predicate match, :valid?, typed
        assert_equal ["br-two-letter-1970"], match.near_misses.map(&:id), typed
      end
    end

    def test_korea_emergency_range_is_its_own_series
      assert_includes kr_ids("9981234"), "kr-emergency-2021"
      assert_includes kr_ids("9991234"), "kr-emergency-2021"
      refute_includes kr_ids("9981234"), "kr-noncommercial-8-heavy-film"

      assert_includes kr_ids("9971234"), "kr-noncommercial-8-heavy-film"
      refute_includes kr_ids("9971234"), "kr-emergency-2021"
    end

    # 건설기계관리법 시행규칙 별표 2 (2022-11-26): "0" + type 01-27 + serial;
    # no car class code starts with 0 in three digits.
    def test_korea_construction_machinery_leading_zero
      assert_includes kr_ids("0124568"), "kr-construction-machinery-2022"
      refute_includes kr_ids("0124568"), "kr-noncommercial-8-film"
      refute_includes kr_ids("0284568"), "kr-construction-machinery-2022", "type 28 is not issued"
      refute_includes kr_ids("1234568"), "kr-construction-machinery-2022"
    end

    # 고시 Art. 5(2) (2026-03-20): vehicle-type digit 1-9, then the use
    # syllable and a use digit 1-9 — a 0 in either place is not issued.
    def test_korea_2026_motorcycle_digits_exclude_zero
      assert_includes kr_ids("112345"), "kr-motorcycle-2026"
      refute_includes kr_ids("102345"), "kr-motorcycle-2026"
      refute_includes kr_ids("012345"), "kr-motorcycle-2026"
    end

    # 제2025-121호 (Annexes 9 and 10, from 2025-12-16): the 11-days-or-more
    # temporary number went from four digits to five; both forms are series.
    def test_korea_temporary_plates_four_and_five_digits
      four = kr_ids("0123")

      assert_includes four, "kr-temporary-long-4digit"
      assert_includes four, "kr-temporary-short-plate-4digit"
      refute_includes four, "kr-temporary-long"

      five = kr_ids("01234")

      assert_includes five, "kr-temporary-long"
      assert_includes five, "kr-temporary-short-plate"
      assert_includes five, "kr-motorcycle-temporary"
      refute_includes five, "kr-temporary-long-4digit"
    end
  end
end
