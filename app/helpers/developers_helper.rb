# frozen_string_literal: true

require "strscan"

# Code samples on the developer pages (cocoscout.com/developers), colored on
# the server so the page needs no script and reads the same to a person, a
# crawler, or a tool reading it as text. Small tokenizers for the few kinds
# of code the docs show: JSON, HTTP requests, shell (curl), JavaScript, and
# HTML. Every token goes through content_tag, so the code is always escaped.
module DevelopersHelper
  CODE_COLORS = {
    key: "text-pink-300", string: "text-emerald-300", number: "text-amber-300", literal: "text-sky-300",
    comment: "text-slate-500", punct: "text-slate-500", method: "text-pink-400 font-semibold",
    path: "text-white", header: "text-sky-300", flag: "text-sky-300", command: "text-pink-300 font-semibold",
    keyword: "text-pink-300", tag: "text-pink-300", attr: "text-sky-300"
  }.freeze

  HTTP_METHOD = /\A(GET|POST|PUT|PATCH|DELETE)(?=\s)/
  JS_KEYWORDS = /(?:const|let|var|function|return|await|async|new|if|else|of|in)\b/
  JS_LITERALS = /(?:true|false|null|undefined)\b/

  def highlight_code(code, lang)
    tokens = case lang.to_s
    when "json" then json_tokens(code)
    when "http" then http_tokens(code)
    when "shell" then shell_tokens(code)
    when "js" then js_tokens(code)
    when "html" then html_tokens(code)
    else [ [ nil, code ] ]
    end
    code_lines(tokens)
  end

  # One block per line with a hanging indent, so a long line that wraps
  # carries on indented under itself instead of back at the left edge.
  def code_lines(tokens)
    lines = [ [] ]
    tokens.each do |kind, text|
      text.split(/(\n)/).each do |part|
        next lines << [] if part == "\n"

        lines.last << (kind ? content_tag(:span, part, class: CODE_COLORS.fetch(kind)) : part) unless part.empty?
      end
    end
    safe_join(lines.map { |parts| content_tag(:span, safe_join(parts), class: "block min-h-6 pl-[4ch] [text-indent:-4ch]") })
  end

  private

  def json_tokens(code)
    s = StringScanner.new(code)
    out = []
    until s.eos?
      if (str = s.scan(/"(?:\\.|[^"\\])*"/))
        out << [ s.check(/\s*:/) ? :key : :string, str ]
      elsif (num = s.scan(/-?\d+(?:\.\d+)?(?![\w])/))
        out << [ :number, num ]
      elsif (lit = s.scan(/(?:true|false|null)\b/))
        out << [ :literal, lit ]
      elsif (p = s.scan(/[{}\[\],:]/))
        out << [ :punct, p ]
      else
        out << [ nil, s.scan(/\s+|[A-Za-z_]\w*|./m) ]
      end
    end
    out
  end

  # "POST /v1/orders" and header lines, with JSON bodies between them.
  def http_tokens(code)
    code.split(/(\n)/).flat_map do |line|
      next [ [ nil, line ] ] if line == "\n" || line.empty?

      if (m = line.match(HTTP_METHOD))
        rest = m.post_match
        path, note = rest.match(/\A(\s+\S+)(.*)\z/m)&.captures || [ rest, "" ]
        [ [ :method, m[0] ], [ :path, path ], [ :comment, note ] ].reject { |_, t| t.empty? }
      elsif (m = line.match(/\A(\d{3})(\s.*)?\z/))
        [ [ :number, m[1] ], [ :comment, m[2].to_s ] ].reject { |_, t| t.empty? }
      elsif (m = line.match(/\A([A-Za-z][\w-]*)(:)(\s.*)\z/))
        [ [ :header, m[1] ], [ :punct, m[2] ], [ :string, m[3] ] ]
      else
        json_tokens(line)
      end
    end
  end

  def shell_tokens(code)
    s = StringScanner.new(code)
    out = []
    until s.eos?
      after_space = s.pos.zero? || s.string[s.pos - 1].match?(/\s/)
      if after_space && (c = s.scan(/#[^\n]*/))
        out << [ :comment, c ]
      elsif (str = s.scan(/'[^']*'|"(?:\\.|[^"\\])*"/))
        out << [ :string, str ]
      elsif after_space && (cmd = s.scan(/(?:curl)\b/))
        out << [ :command, cmd ]
      elsif after_space && (flag = s.scan(/--?[A-Za-z][\w-]*/))
        out << [ :flag, flag ]
      elsif (sub = s.scan(/\$\([^)]*\)/))
        out << [ :literal, sub ]
      elsif (bs = s.scan(/\\(?=\n|\z)/))
        out << [ :punct, bs ]
      else
        out << [ nil, s.scan(/\s+|[^\s'"\\$#]+|./m) ]
      end
    end
    out
  end

  def js_tokens(code)
    s = StringScanner.new(code)
    out = []
    until s.eos?
      if (c = s.scan(%r{//[^\n]*}))
        out << [ :comment, c ]
      elsif (str = s.scan(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`/))
        out << [ :string, str ]
      elsif (kw = s.scan(JS_KEYWORDS))
        out << [ :keyword, kw ]
      elsif (lit = s.scan(JS_LITERALS))
        out << [ :literal, lit ]
      elsif (num = s.scan(/\d+(?:\.\d+)?\b/))
        out << [ :number, num ]
      else
        out << [ nil, s.scan(/\s+|[A-Za-z_$][\w$]*|./m) ]
      end
    end
    out
  end

  def html_tokens(code)
    s = StringScanner.new(code)
    out = []
    until s.eos?
      if (tag = s.scan(%r{</?[\w-]+|/?>}))
        out << [ :tag, tag ]
      elsif (attr = s.scan(/[\w-]+(?==)/))
        out << [ :attr, attr ]
      elsif (str = s.scan(/"[^"]*"/))
        out << [ :string, str ]
      elsif (eq = s.scan(/=/))
        out << [ :punct, eq ]
      else
        out << [ nil, s.scan(/\s+|[^\s<>"=\/]+|./m) ]
      end
    end
    out
  end
end
