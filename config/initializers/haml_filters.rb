# typed: false
# frozen_string_literal: true

# The :javascript and :css filters, with the nonce the content security policy
# asks for.
module HamlNonceFilters
  class Base < Haml::Filters::TextBase
    def compile(node)
      temple = [ :multi, [ :static, "<#{self.class::TAG} " ], [ :dynamic, "tag.attributes(nonce: content_security_policy_nonce)" ], [ :static, ">\n" ] ]
      compile_text!(temple, node, "  ")
      temple << [ :static, "\n</#{self.class::TAG}>" ]
    end
  end

  class Javascript < Base
    TAG = "script"
  end

  class Css < Base
    TAG = "style"
  end
end

Haml::Filters.registered[:javascript] = HamlNonceFilters::Javascript
Haml::Filters.registered[:css] = HamlNonceFilters::Css
