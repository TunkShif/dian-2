module Bot
  module Commands
    class ThreadQuiz < Command
      include MessageInterceptor

      CHOICE_LETTERS  = ["A", "B", "C", "D", "E"]
      MIN_CHOICES     = 3
      DEFAULT_CHOICES = 4
      MAX_CHOICES     = 5
      DEFAULT_TIMEOUT = 30.seconds

      DIFFICULTY_MAP = {
        "easy"   => 3,
        "normal" => 4,
        "hard"   => 5,
      }

      private class ActiveRound
        getter question : Archive::QuizQuestion
        getter guessed_users : Set(String)
        getter cancel : Channel(Nil)

        def initialize(@question : Archive::QuizQuestion)
          @guessed_users = Set(String).new
          @cancel = Channel(Nil).new(1)
        end
      end

      command "thread:quiz", aliases: ["quiz", "guess"]
      category "archive"
      throttle 5.seconds
      usage I18n.t("bot.thread_quiz.usage")
      description I18n.t("bot.thread_quiz.description")
      details I18n.t("bot.thread_quiz.details")
      examples I18n.t("bot.thread_quiz.examples")

      def initialize(
        @service : Archive::Service = Archive::Service.new,
        @timeout : Time::Span = DEFAULT_TIMEOUT,
        @location : Time::Location = Archive::Service::ASIA_SHANGHAI,
      )
        @rounds = {} of String => ActiveRound
        @mutex = Mutex.new
      end

      def throttle_key(request : Request) : String
        "#{request.group_id}:#{request.sender_id}:#{name}"
      end

      def call(ctx : Context) : Nil
        unless ctx.request.extra_segments.empty?
          ctx.reply_usage(I18n.t("bot.thread_quiz.invalid_args"))
          return
        end

        choice_count = parse_choice_count(ctx.arg_tokens)
        unless choice_count
          ctx.reply_usage(I18n.t("bot.thread_quiz.invalid_difficulty", min: MIN_CHOICES, max: MAX_CHOICES))
          return
        end

        if active?(ctx.group_id)
          ctx.reply(I18n.t("bot.thread_quiz.already_active"))
          return
        end

        question = @service.random_quiz_question(ctx.group_id, choice_count: choice_count)
        unless question
          ctx.reply(I18n.t("bot.thread_quiz.not_enough_data"))
          return
        end

        round = ActiveRound.new(question)
        started = @mutex.synchronize do
          if @rounds.has_key?(ctx.group_id)
            false
          else
            @rounds[ctx.group_id] = round
            true
          end
        end

        unless started
          ctx.reply(I18n.t("bot.thread_quiz.already_active"))
          return
        end

        letters = CHOICE_LETTERS[0, question.choices.size]
        prompt = Archive::QuizPromptMessage.new(
          quote_text: question.quote_text,
          choices: question.choices,
          letters: letters,
          timeout_seconds: @timeout.total_seconds.to_i,
        ).to_s.strip

        ctx.reply(prompt)
        spawn_timeout(ctx.group_id, round, ctx.napcat)
      end

      def handle_message(event : NapCat::Event::GroupMessage, napcat : NapCat::Client) : Bool
        group_id = event.group_id.to_s
        round = @mutex.synchronize { @rounds[group_id]? }
        return false unless round

        choice_idx = parse_choice_index(event.segments, round.question.choices.size)
        return false unless choice_idx

        sender_id = event.user_id.to_s
        outcome = evaluate_guess(group_id, round, sender_id, choice_idx)
        return true if outcome == :duplicate || outcome == :stale

        guesser = event.sender.try(&.display_name) || sender_id
        letter = CHOICE_LETTERS[choice_idx]

        if outcome == :correct
          answer = round.question.answer
          napcat.send_group_msg(
            group_id,
            I18n.t(
              "archive.quiz.correct",
              winner: guesser,
              letter: letter,
              speaker: answer.sender_name,
              date: format_date(round.question.thread.archived_at),
              id: round.question.thread.id!,
            ),
          )
        else
          picked = round.question.choices[choice_idx]
          napcat.send_group_msg(
            group_id,
            I18n.t(
              "archive.quiz.wrong",
              guesser: guesser,
              letter: letter,
              picked: picked.sender_name,
            ),
          )
        end

        true
      end

      def active?(group_id : String) : Bool
        @mutex.synchronize { @rounds.has_key?(group_id) }
      end

      def stop : Nil
        rounds = @mutex.synchronize do
          active = @rounds.values
          @rounds.clear
          active
        end
        rounds.each { |round| round.cancel.close unless round.cancel.closed? }
      end

      private def evaluate_guess(
        group_id : String,
        round : ActiveRound,
        sender_id : String,
        choice_idx : Int32,
      ) : Symbol
        @mutex.synchronize do
          return :stale unless @rounds[group_id]? == round
          return :duplicate if round.guessed_users.includes?(sender_id)

          round.guessed_users << sender_id
          if choice_idx == round.question.answer_index
            @rounds.delete(group_id)
            round.cancel.close unless round.cancel.closed?
            :correct
          else
            :wrong
          end
        end
      end

      private def spawn_timeout(group_id : String, round : ActiveRound, napcat : NapCat::Client) : Nil
        spawn(name: "thread-quiz-timeout") do
          select
          when round.cancel.receive?
            Log.debug { "quiz round ended before timeout (group_id=#{group_id})" }
          when timeout(@timeout)
            expired = @mutex.synchronize do
              if @rounds[group_id]? == round
                @rounds.delete(group_id)
                true
              else
                false
              end
            end

            if expired
              send_timeout_reveal(group_id, round.question, napcat)
            end
          end
        end
      end

      private def send_timeout_reveal(
        group_id : String,
        question : Archive::QuizQuestion,
        napcat : NapCat::Client,
      ) : Nil
        answer = question.answer
        letter = CHOICE_LETTERS[question.answer_index]
        napcat.send_group_msg(
          group_id,
          I18n.t(
            "archive.quiz.timeout",
            letter: letter,
            speaker: answer.sender_name,
            date: format_date(question.thread.archived_at),
            id: question.thread.id!,
          ),
        )
      rescue ex
        Log.warn(exception: ex) { "failed to send quiz timeout reveal (group_id=#{group_id}, error=#{ex.message})" }
      end

      private def parse_choice_index(segments : Array(NapCat::Segment), choice_count : Int32) : Int32?
        idx = 0
        has_reply = false

        if (first = segments[idx]?) && first.is_a?(NapCat::Segment::Reply)
          has_reply = true
          idx += 1
        end

        while has_reply && (seg = segments[idx]?) && seg.is_a?(NapCat::Segment::At)
          idx += 1
        end

        remaining = idx < segments.size ? segments[idx..] : [] of NapCat::Segment
        return nil if remaining.empty?
        return nil unless remaining.all?(NapCat::Segment::Text)

        text = remaining.map { |s| s.as(NapCat::Segment::Text).text }.join.strip.upcase
        return nil unless text.size == 1

        CHOICE_LETTERS[0, choice_count].index(text)
      end

      private def parse_choice_count(tokens : Array(String)) : Int32?
        return DEFAULT_CHOICES if tokens.empty?
        return nil if tokens.size > 1

        token = tokens.first.downcase
        if mapped = DIFFICULTY_MAP[token]?
          return mapped
        end

        parsed = token.to_i?
        return nil unless parsed && parsed >= MIN_CHOICES && parsed <= MAX_CHOICES

        parsed
      end

      private def format_date(time : Time?) : String
        return I18n.t("archive.placeholders.unknown_date") unless time
        time.in(@location).to_s("%Y-%m-%d")
      end
    end
  end
end
