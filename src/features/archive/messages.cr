require "ecr"

module Archive
  struct InlineHeaderMessage
    def initialize(
      @thread_id : Int64,
      @date : String,
      @sender : String,
    )
    end

    ECR.def_to_s "#{__DIR__}/../../templates/archive/inline_header.txt.ecr"
  end

  struct OnThisDayBannerMessage
    def initialize(
      @target_label : String,
      @window_days : Int32,
      @count : Int32,
      @single_years_ago : Int32? = nil,
      @single_date : String? = nil,
      @single_sender : String? = nil,
    )
    end

    ECR.def_to_s "#{__DIR__}/../../templates/archive/on_this_day_banner.txt.ecr"
  end

  struct QuizPromptMessage
    def initialize(
      @quote_text : String,
      @choices : Array(QuizChoice),
      @letters : Array(String),
      @timeout_seconds : Int32,
    )
      @letters_hint = @letters.join("/")
    end

    ECR.def_to_s "#{__DIR__}/../../templates/archive/quiz_prompt.txt.ecr"
  end
end
