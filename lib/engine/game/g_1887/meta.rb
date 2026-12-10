# frozen_string_literal: true

require_relative '../meta'

module Engine
  module Game
    module G1887
      module Meta
        include Game::Meta

        DEV_STAGE = :prealpha

        GAME_DESIGNER = 'Jon'
        GAME_LOCATION = 'Argentina'
        # the rulebook, served by the site from public/rules (a relative path: it works on every host)
        GAME_RULES_URL = 'https://1887game.com/rules/1887_rules.pdf'

        PLAYER_RANGE = [2, 4].freeze

        OPTIONAL_RULES = [
          {
            sym: :two_six_trains,
            short_name: 'Two 6-trains',
            desc: 'Only two 6-trains are available instead of three.',
          },
          {
            sym: :four_four_trains,
            short_name: 'Four 4-trains',
            desc: 'There are four 4-trains instead of three.',
          },
          {
            sym: :two_player_retired_chain,
            short_name: 'Two players: third chain retired (prototype)',
            desc: 'With two players, only two Charters are auctioned; the third Finance House starts retired and may be ' \
                  'started later. Ignored with three or four players.',
          },
        ].freeze
      end
    end
  end
end
