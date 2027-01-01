# Converts ANSI SGR escape sequences to HTML <span> tags.
# Handles standard colors (30-37, 40-47), bright colors (90-97, 100-107),
# bold (1), and reset (0). Unknown codes are silently ignored.
#
# The colors are the palette of styles/code.css, which fits the light and the
# dark theme. It has no bright variants except gray, the bright black.
class AnsiToHtml
  COLORS = %w[black red green yellow blue magenta cyan white].freeze

  ESC_RE = /\e\[([0-9;]*)m/

  def self.convert(text)
    new.convert(text)
  end

  def convert(text)
    return '' if text.nil?

    open_spans = 0
    result = ERB::Util.html_escape(text).gsub(ESC_RE) do
      codes = Regexp.last_match(1).split(';').map(&:to_i)
      html, open_spans = process_codes(codes, open_spans)
      html
    end

    result + ('</span>' * open_spans)
  end

  private

  def process_codes(codes, open_spans)
    html = +''

    if codes.empty? || codes.include?(0)
      html << ('</span>' * open_spans)
      open_spans = 0
      codes = codes.reject(&:zero?)
    end

    styles = codes.filter_map { |c| code_to_style(c) }
    if styles.any?
      html << "<span style=\"#{styles.join(';')}\">"
      open_spans += 1
    end

    [html, open_spans]
  end

  def code_to_style(code)
    case code
    when 1 then 'font-weight:bold'
    when 2 then 'opacity:0.7'
    when 3 then 'font-style:italic'
    when 4 then 'text-decoration:underline'
    when 30..37 then "color:#{color(code - 30)}"
    when 40..47 then background(color(code - 40))
    when 90..97 then "color:#{bright_color(code - 90)}"
    when 100..107 then background(bright_color(code - 100))
    end
  end

  def color(index)
    "var(--code-#{COLORS[index]})"
  end

  def bright_color(index)
    index.zero? ? 'var(--code-gray)' : color(index)
  end

  # A tint, so that text in any color of the palette stays readable on it.
  def background(color)
    "background-color:color-mix(in oklab,#{color} 20%,transparent)"
  end
end
